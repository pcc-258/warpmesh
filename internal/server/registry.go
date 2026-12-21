package server

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/pcc-258/warpmesh/internal/protocol"

	"golang.org/x/crypto/bcrypt"
	_ "modernc.org/sqlite"
)

// Forwarding policy values for devices.forward_policy. "any" is the default so
// a freshly enrolled device can reach every peer without extra configuration.
const (
	ForwardPolicyAny        = "any"
	ForwardPolicyRestricted = "restricted"
)

// ValidForwardPolicy reports whether p is a policy the relay understands.
func ValidForwardPolicy(p string) bool {
	return p == ForwardPolicyAny || p == ForwardPolicyRestricted
}

// Device is the persisted metadata for one managed device.
type Device struct {
	ID            string                       `json:"id"`
	Name          string                       `json:"name"`
	Hostname      string                       `json:"hostname"`
	OS            string                       `json:"os"`
	Arch          string                       `json:"arch"`
	LANIPs        []string                     `json:"lanIPs,omitempty"`
	Group         string                       `json:"group,omitempty"`
	ForwardPolicy string                       `json:"forwardPolicy"`
	CreatedAt     time.Time                    `json:"createdAt"`
	LastSeen      time.Time                    `json:"lastSeen"`
	Online        bool                         `json:"online"`
	Capabilities  *protocol.DeviceCapabilities `json:"capabilities"`
	Version       string                       `json:"version"`
	UpdateState   string                       `json:"updateState"`
	UpdateError   string                       `json:"updateError"`
	UpdateVersion string                       `json:"updateVersion"`
	UpdateService string                       `json:"updateService"`
}

// ForwardGrant authorizes a restricted source device to reach a target device
// (or "*" for any device) on an inclusive TCP port range.
type ForwardGrant struct {
	SourceDevice string    `json:"sourceDevice"`
	TargetDevice string    `json:"targetDevice"`
	PortMin      int       `json:"portMin"`
	PortMax      int       `json:"portMax"`
	CreatedAt    time.Time `json:"createdAt"`
}

// ForwardPolicyRecord pairs one device with its policy and grant count.
type ForwardPolicyRecord struct {
	DeviceID      string `json:"deviceId"`
	Name          string `json:"name"`
	ForwardPolicy string `json:"forwardPolicy"`
	GrantCount    int    `json:"grantCount"`
}

// User is an operator account that can log into the console.
type User struct {
	ID        int64         `json:"id"`
	Username  string        `json:"username"`
	Role      string        `json:"role"`
	DeviceIDs []string      `json:"deviceIds"`
	Grants    []DeviceGrant `json:"grants"`
	ExpiresAt time.Time     `json:"expiresAt,omitempty"`
	CreatedAt time.Time     `json:"createdAt"`
}

// DeviceKey is a per-device credential. Token is only present on create.
type DeviceKey struct {
	DeviceID  string    `json:"deviceId"`
	Name      string    `json:"name"`
	CreatedAt time.Time `json:"createdAt"`
	ExpiresAt time.Time `json:"expiresAt,omitempty"`
	Token     string    `json:"token,omitempty"`
}

// Invite is a one-time enrollment code.
type Invite struct {
	Code      string    `json:"code"`
	Name      string    `json:"name"`
	ExpiresAt time.Time `json:"expiresAt"`
	CreatedAt time.Time `json:"createdAt"`
}

// AuditEntry records a security-relevant event.
type AuditEntry struct {
	ID        int64     `json:"id"`
	Actor     string    `json:"actor"`
	Action    string    `json:"action"`
	Target    string    `json:"target"`
	Detail    string    `json:"detail"`
	CreatedAt time.Time `json:"createdAt"`
}

// ConnectionRecord is one console or device-to-device session observed by the relay.
type ConnectionRecord struct {
	ID              string     `json:"id"`
	Actor           string     `json:"actor"`
	DeviceID        string     `json:"deviceId"`
	DeviceName      string     `json:"deviceName"`
	PeerDeviceID    string     `json:"peerDeviceId,omitempty"`
	PeerDeviceName  string     `json:"peerDeviceName,omitempty"`
	Service         string     `json:"service"`
	Transport       string     `json:"transport"`
	State           string     `json:"state"`
	ClientIP        string     `json:"clientIp,omitempty"`
	BytesToDevice   int64      `json:"bytesToDevice"`
	BytesFromDevice int64      `json:"bytesFromDevice"`
	StartedAt       time.Time  `json:"startedAt"`
	EndedAt         *time.Time `json:"endedAt,omitempty"`
}

const registrySchema = `
CREATE TABLE IF NOT EXISTS devices (
	id         TEXT PRIMARY KEY,
	name       TEXT NOT NULL,
	hostname   TEXT NOT NULL,
	os         TEXT NOT NULL,
	arch       TEXT NOT NULL,
	lan_ips    TEXT NOT NULL DEFAULT '[]',
	group_name TEXT NOT NULL DEFAULT '',
	forward_policy TEXT NOT NULL DEFAULT 'any',
	created_at TEXT NOT NULL,
	last_seen  TEXT NOT NULL,
	online     INTEGER NOT NULL DEFAULT 0,
	version TEXT NOT NULL DEFAULT '',
	update_state TEXT NOT NULL DEFAULT 'idle',
	update_error TEXT NOT NULL DEFAULT '',
	update_version TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS users (
	id            INTEGER PRIMARY KEY AUTOINCREMENT,
	username      TEXT UNIQUE NOT NULL,
	password_hash TEXT NOT NULL,
	role          TEXT NOT NULL DEFAULT 'admin',
	created_at    TEXT NOT NULL,
	expires_at    TEXT NOT NULL DEFAULT '',
	device_ids    TEXT NOT NULL DEFAULT '[]',
	grants        TEXT NOT NULL DEFAULT '[]'
);

CREATE TABLE IF NOT EXISTS sessions (
	token_hash   TEXT PRIMARY KEY,
	username     TEXT NOT NULL,
	expires_at   TEXT NOT NULL,
	created_at   TEXT NOT NULL,
	last_seen_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS device_keys (
	device_id  TEXT PRIMARY KEY,
	token_hash TEXT NOT NULL,
	name       TEXT NOT NULL,
	created_at TEXT NOT NULL,
	expires_at TEXT NOT NULL DEFAULT ''
);

CREATE TABLE IF NOT EXISTS invite_codes (
	code       TEXT PRIMARY KEY,
	name       TEXT NOT NULL,
	expires_at TEXT NOT NULL,
	created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS audit_log (
	id         INTEGER PRIMARY KEY AUTOINCREMENT,
	actor      TEXT NOT NULL,
	action     TEXT NOT NULL,
	target     TEXT NOT NULL,
	detail     TEXT NOT NULL DEFAULT '',
	created_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS connection_sessions (
	id               TEXT PRIMARY KEY,
	actor            TEXT NOT NULL,
	device_id        TEXT NOT NULL,
	peer_device_id   TEXT NOT NULL DEFAULT '',
	service          TEXT NOT NULL,
	transport        TEXT NOT NULL,
	state            TEXT NOT NULL,
	client_ip        TEXT NOT NULL DEFAULT '',
	bytes_to_device  INTEGER NOT NULL DEFAULT 0,
	bytes_from_device INTEGER NOT NULL DEFAULT 0,
	started_at       TEXT NOT NULL,
	ended_at         TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS connection_sessions_started_at_idx ON connection_sessions(started_at);

CREATE TABLE IF NOT EXISTS connection_traffic (
	connection_id    TEXT NOT NULL,
	bucket_start     TEXT NOT NULL,
	bytes_to_device  INTEGER NOT NULL DEFAULT 0,
	bytes_from_device INTEGER NOT NULL DEFAULT 0,
	PRIMARY KEY (connection_id, bucket_start)
);
CREATE INDEX IF NOT EXISTS connection_traffic_bucket_idx ON connection_traffic(bucket_start);

CREATE TABLE IF NOT EXISTS forward_grants (
	source_device TEXT NOT NULL,
	target_device TEXT NOT NULL,
	port_min INTEGER NOT NULL,
	port_max INTEGER NOT NULL,
	created_at TEXT NOT NULL,
	PRIMARY KEY (source_device, target_device, port_min, port_max)
);
CREATE INDEX IF NOT EXISTS forward_grants_source_idx ON forward_grants(source_device);
`

// Registry keeps the device catalog and access metadata in SQLite.
type Registry struct {
	mu sync.RWMutex
	db *sql.DB
}

// NewRegistry opens the SQLite database and resets liveness state.
func NewRegistry(dataDir string) (*Registry, error) {
	dsn := ":memory:"
	if dataDir != "" {
		if err := os.MkdirAll(dataDir, 0o755); err != nil {
			return nil, err
		}
		dsn = filepath.Join(dataDir, "devices.db")
	}
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	if err := db.Ping(); err != nil {
		_ = db.Close()
		return nil, err
	}
	r := &Registry{db: db}
	if _, err := db.Exec(registrySchema); err != nil {
		_ = db.Close()
		return nil, err
	}
	if err := r.ensureColumn("devices", "group_name", "group_name TEXT NOT NULL DEFAULT ''"); err != nil {
		_ = db.Close()
		return nil, err
	}
	if err := r.ensureColumn("devices", "forward_policy", "forward_policy TEXT NOT NULL DEFAULT 'any'"); err != nil {
		_ = db.Close()
		return nil, err
	}
	for _, column := range []struct {
		name string
		ddl  string
	}{
		{"version", "version TEXT NOT NULL DEFAULT ''"},
		{"update_state", "update_state TEXT NOT NULL DEFAULT 'idle'"},
		{"update_error", "update_error TEXT NOT NULL DEFAULT ''"},
		{"update_version", "update_version TEXT NOT NULL DEFAULT ''"},
		{"update_service", "update_service TEXT NOT NULL DEFAULT ''"},
	} {
		if err := r.ensureColumn("devices", column.name, column.ddl); err != nil {
			_ = db.Close()
			return nil, err
		}
	}
	if err := r.ensureColumn("device_keys", "expires_at", "expires_at TEXT NOT NULL DEFAULT ''"); err != nil {
		_ = db.Close()
		return nil, err
	}
	if err := r.ensureColumn("users", "expires_at", "expires_at TEXT NOT NULL DEFAULT ''"); err != nil {
		_ = db.Close()
		return nil, err
	}
	if err := r.ensureColumn("users", "device_ids", "device_ids TEXT NOT NULL DEFAULT '[]'"); err != nil {
		_ = db.Close()
		return nil, err
	}
	if err := r.ensureColumn("users", "grants", "grants TEXT NOT NULL DEFAULT '[]'"); err != nil {
		_ = db.Close()
		return nil, err
	}
	if _, err := db.Exec("UPDATE connection_sessions SET state = 'interrupted', ended_at = ? WHERE state IN ('active', 'pending')", time.Now().Format(time.RFC3339Nano)); err != nil {
		_ = db.Close()
		return nil, err
	}
	// Nodes reconnect after a restart; nothing is online until it says hello.
	if _, err := db.Exec("UPDATE devices SET online = 0"); err != nil {
		_ = db.Close()
		return nil, err
	}
	return r, nil
}

// StartConnection persists the beginning of a terminal, desktop, file, or tunnel session.
func (r *Registry) StartConnection(actor, deviceID, peerDeviceID, service, transport, clientIP string) (string, error) {
	id := newID()
	now := time.Now().UTC()
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec(`INSERT INTO connection_sessions
		(id, actor, device_id, peer_device_id, service, transport, state, client_ip, started_at)
		VALUES (?, ?, ?, ?, ?, ?, 'active', ?, ?)`, id, actor, deviceID, peerDeviceID, service, transport, clientIP, now.Format(time.RFC3339Nano))
	return id, err
}

// SetConnectionTransport records whether a tunnel became direct or used the relay.
func (r *Registry) SetConnectionTransport(id, transport string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("UPDATE connection_sessions SET transport = ? WHERE id = ?", transport, id)
	return err
}

// AddConnectionTraffic adds observed bytes to a session. Direct tunnel bytes are not observable here.
func (r *Registry) AddConnectionTraffic(id string, toDevice, fromDevice int64) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	tx, err := r.db.Begin()
	if err != nil {
		return err
	}
	if _, err := tx.Exec("UPDATE connection_sessions SET bytes_to_device = bytes_to_device + ?, bytes_from_device = bytes_from_device + ? WHERE id = ?", toDevice, fromDevice, id); err != nil {
		_ = tx.Rollback()
		return err
	}
	bucket := time.Now().UTC().Truncate(time.Hour).Format(time.RFC3339Nano)
	if _, err := tx.Exec(`INSERT INTO connection_traffic(connection_id, bucket_start, bytes_to_device, bytes_from_device)
		VALUES (?, ?, ?, ?) ON CONFLICT(connection_id, bucket_start) DO UPDATE SET
		bytes_to_device = bytes_to_device + excluded.bytes_to_device,
		bytes_from_device = bytes_from_device + excluded.bytes_from_device`, id, bucket, toDevice, fromDevice); err != nil {
		_ = tx.Rollback()
		return err
	}
	return tx.Commit()
}

// EndConnection marks a session terminal and stores its end time.
func (r *Registry) EndConnection(id, state string) error {
	if state != "closed" && state != "failed" && state != "interrupted" {
		state = "closed"
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("UPDATE connection_sessions SET state = ?, ended_at = ? WHERE id = ? AND ended_at = ''", state, time.Now().UTC().Format(time.RFC3339Nano), id)
	return err
}

// ListConnections returns the most recent sessions that started in the requested time range.
func (r *Registry) ListConnections(since time.Time, limit int) []ConnectionRecord {
	if limit <= 0 || limit > 5000 {
		limit = 1000
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query(`SELECT c.id, c.actor, c.device_id, COALESCE(d.name, c.device_id),
		c.peer_device_id, COALESCE(p.name, c.peer_device_id), c.service, c.transport, c.state,
		c.client_ip, c.bytes_to_device, c.bytes_from_device, c.started_at, c.ended_at
		FROM connection_sessions c
		LEFT JOIN devices d ON d.id = c.device_id
		LEFT JOIN devices p ON p.id = c.peer_device_id
		WHERE julianday(c.started_at) >= julianday(?) ORDER BY c.started_at DESC LIMIT ?`, since.UTC().Format(time.RFC3339Nano), limit)
	if err != nil {
		return []ConnectionRecord{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]ConnectionRecord, 0)
	for rows.Next() {
		var item ConnectionRecord
		var started, ended string
		if err := rows.Scan(&item.ID, &item.Actor, &item.DeviceID, &item.DeviceName,
			&item.PeerDeviceID, &item.PeerDeviceName, &item.Service, &item.Transport, &item.State,
			&item.ClientIP, &item.BytesToDevice, &item.BytesFromDevice, &started, &ended); err != nil {
			continue
		}
		item.StartedAt, _ = time.Parse(time.RFC3339Nano, started)
		if ended != "" {
			parsed, err := time.Parse(time.RFC3339Nano, ended)
			if err == nil {
				item.EndedAt = &parsed
			}
		}
		out = append(out, item)
	}
	return out
}

// ConnectionTrafficRecord is an hourly, VPS-observed traffic sample for one device session.
type ConnectionTrafficRecord struct {
	DeviceID        string
	BucketStart     time.Time
	BytesToDevice   int64
	BytesFromDevice int64
}

// ListConnectionTraffic returns relay traffic buckets since the requested time.
func (r *Registry) ListConnectionTraffic(since time.Time, limit int) []ConnectionTrafficRecord {
	if limit <= 0 || limit > 50000 {
		limit = 10000
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query(`SELECT c.device_id, t.bucket_start, t.bytes_to_device, t.bytes_from_device
		FROM connection_traffic t JOIN connection_sessions c ON c.id = t.connection_id
		WHERE julianday(t.bucket_start) >= julianday(?) ORDER BY t.bucket_start DESC LIMIT ?`, since.UTC().Format(time.RFC3339Nano), limit)
	if err != nil {
		return []ConnectionTrafficRecord{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]ConnectionTrafficRecord, 0)
	for rows.Next() {
		var item ConnectionTrafficRecord
		var started string
		if err := rows.Scan(&item.DeviceID, &started, &item.BytesToDevice, &item.BytesFromDevice); err != nil {
			continue
		}
		item.BucketStart, _ = time.Parse(time.RFC3339Nano, started)
		out = append(out, item)
	}
	return out
}

func (r *Registry) ensureColumn(table, column, ddl string) error {
	rows, err := r.db.Query("PRAGMA table_info(" + table + ")")
	if err != nil {
		return err
	}
	defer func() { _ = rows.Close() }()
	found := false
	for rows.Next() {
		var cid int
		var name, typ string
		var notNull, pk int
		var def any
		if err := rows.Scan(&cid, &name, &typ, &notNull, &def, &pk); err != nil {
			return err
		}
		if name == column {
			found = true
		}
	}
	if found {
		return nil
	}
	_, err = r.db.Exec("ALTER TABLE " + table + " ADD COLUMN " + ddl)
	return err
}

// Close releases the database handle.
func (r *Registry) Close() error {
	return r.db.Close()
}

// userSelectColumns lists the user columns in scanUser order.
const userSelectColumns = "id, username, role, created_at, expires_at, device_ids, grants"

type rowScanner interface {
	Scan(dest ...any) error
}

func scanUser(scanner rowScanner) (User, error) {
	var u User
	var created, expires, deviceIDs, grants string
	if err := scanner.Scan(&u.ID, &u.Username, &u.Role, &created, &expires, &deviceIDs, &grants); err != nil {
		return User{}, err
	}
	u.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
	if expires != "" {
		u.ExpiresAt, _ = time.Parse(time.RFC3339Nano, expires)
	}
	_ = json.Unmarshal([]byte(deviceIDs), &u.DeviceIDs)
	_ = json.Unmarshal([]byte(grants), &u.Grants)
	if u.DeviceIDs == nil {
		u.DeviceIDs = []string{}
	}
	if u.Grants == nil {
		u.Grants = []DeviceGrant{}
	}
	return u, nil
}

func (r *Registry) adminCountLocked() (int, error) {
	var count int
	err := r.db.QueryRow("SELECT COUNT(*) FROM users WHERE role = 'admin'").Scan(&count)
	return count, err
}

func normalizeDeviceIDs(ids []string) []string {
	seen := make(map[string]bool, len(ids))
	out := make([]string, 0, len(ids))
	for _, raw := range ids {
		id := strings.TrimSpace(raw)
		if id == "" || seen[id] {
			continue
		}
		seen[id] = true
		out = append(out, id)
	}
	sort.Strings(out)
	if out == nil {
		out = []string{}
	}
	return out
}

func deviceIDsFromGrants(grants []DeviceGrant) []string {
	ids := make([]string, 0, len(grants))
	for _, grant := range grants {
		if grant.DeviceID != "" && grant.DeviceID != "*" {
			ids = append(ids, grant.DeviceID)
		}
	}
	return normalizeDeviceIDs(ids)
}

// EnsureUser creates the initial owner account when no owner exists yet.
func (r *Registry) EnsureUser(username, password, role string) error {
	if username == "" || password == "" {
		return errors.New("username and password are required")
	}
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
	if err != nil {
		return err
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	var count int
	if err := r.db.QueryRow("SELECT COUNT(*) FROM users WHERE username = ?", username).Scan(&count); err != nil {
		return err
	}
	if count > 0 {
		return nil
	}
	if role == "admin" {
		admins, err := r.adminCountLocked()
		if err != nil {
			return err
		}
		if admins > 0 {
			return nil
		}
	}
	_, err = r.db.Exec("INSERT INTO users (username, password_hash, role, created_at, expires_at, device_ids, grants) VALUES (?, ?, ?, ?, '', '[]', '[]')",
		username, string(hash), role, time.Now().Format(time.RFC3339Nano))
	return err
}

// ValidateUser checks credentials and returns the user.
func (r *Registry) ValidateUser(username, password string) (User, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var u User
	var hash, expires, deviceIDs, grants string
	if err := r.db.QueryRow("SELECT id, username, role, password_hash, expires_at, device_ids, grants FROM users WHERE username = ?", username).
		Scan(&u.ID, &u.Username, &u.Role, &hash, &expires, &deviceIDs, &grants); err != nil {
		return User{}, errors.New("invalid credentials")
	}
	if bcrypt.CompareHashAndPassword([]byte(hash), []byte(password)) != nil {
		return User{}, errors.New("invalid credentials")
	}
	if expires != "" {
		expiresTime, err := time.Parse(time.RFC3339Nano, expires)
		if err == nil && time.Now().After(expiresTime) {
			return User{}, errors.New("account expired")
		}
		u.ExpiresAt = expiresTime
	}
	_ = json.Unmarshal([]byte(deviceIDs), &u.DeviceIDs)
	_ = json.Unmarshal([]byte(grants), &u.Grants)
	if u.DeviceIDs == nil {
		u.DeviceIDs = []string{}
	}
	if u.Grants == nil {
		u.Grants = []DeviceGrant{}
	}
	return u, nil
}

func (r *Registry) GetUser(username string) (User, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.getUserLocked(username)
}

func (r *Registry) getUserLocked(username string) (User, error) {
	row := r.db.QueryRow("SELECT "+userSelectColumns+" FROM users WHERE username = ?", username)
	u, err := scanUser(row)
	if err != nil {
		return User{}, err
	}
	return u, nil
}

func (r *Registry) ListUsers() []User {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query("SELECT " + userSelectColumns + " FROM users ORDER BY username COLLATE NOCASE")
	if err != nil {
		return []User{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]User, 0)
	for rows.Next() {
		u, err := scanUser(rows)
		if err != nil {
			continue
		}
		out = append(out, u)
	}
	return out
}

func (r *Registry) CreateUser(username, password, role string, deviceIDs []string, expiresAt time.Time) error {
	return r.CreateUserWithGrants(username, password, role, deviceIDs, nil, expiresAt)
}

// CreateUserWithGrants creates an operator or the first owner account.
func (r *Registry) CreateUserWithGrants(username, password, role string, deviceIDs []string, grants []DeviceGrant, expiresAt time.Time) error {
	if username == "" || password == "" {
		return errors.New("username and password are required")
	}
	if role == "" {
		role = "operator"
	}
	if role != "admin" && role != "operator" {
		return errors.New("role must be admin or operator")
	}
	normalizedGrants, err := normalizeGrants(grants)
	if err != nil {
		return err
	}
	_ = deviceIDs // retained in the signature for callers; grants are authoritative.
	normalizedDeviceIDs := deviceIDsFromGrants(normalizedGrants)
	hash, err := bcrypt.GenerateFromPassword([]byte(password), bcrypt.DefaultCost)
	if err != nil {
		return err
	}
	rawDevices, _ := json.Marshal(normalizedDeviceIDs)
	rawGrants, _ := json.Marshal(normalizedGrants)
	r.mu.Lock()
	defer r.mu.Unlock()
	if role == "admin" {
		admins, err := r.adminCountLocked()
		if err != nil {
			return err
		}
		if admins > 0 {
			return errors.New("owner already exists; transfer ownership instead")
		}
	}
	_, err = r.db.Exec("INSERT INTO users (username, password_hash, role, created_at, expires_at, device_ids, grants) VALUES (?, ?, ?, ?, ?, ?, ?)",
		username, string(hash), role, time.Now().Format(time.RFC3339Nano), formatTime(expiresAt), string(rawDevices), string(rawGrants))
	return err
}

func (r *Registry) UpdateUser(username string, password *string, role *string, deviceIDs *[]string, expiresAt *time.Time) error {
	return r.UpdateUserWithGrants(username, password, role, deviceIDs, nil, expiresAt)
}

// UpdateUserWithGrants updates an account. Nil pointers mean "leave unchanged".
func (r *Registry) UpdateUserWithGrants(username string, password *string, role *string, deviceIDs *[]string, grants *[]DeviceGrant, expiresAt *time.Time) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	u, err := r.getUserLocked(username)
	if err != nil {
		return errors.New("user not found")
	}
	if role != nil {
		if *role != "admin" && *role != "operator" {
			return errors.New("role must be admin or operator")
		}
		if u.Role == "admin" && *role != "admin" {
			admins, err := r.adminCountLocked()
			if err != nil {
				return err
			}
			if admins <= 1 {
				return errors.New("cannot demote the last admin")
			}
		}
		if u.Role != "admin" && *role == "admin" {
			admins, err := r.adminCountLocked()
			if err != nil {
				return err
			}
			if admins > 0 {
				return errors.New("owner already exists; transfer ownership instead")
			}
		}
	}
	newGrants := u.Grants
	if grants != nil {
		newGrants, err = normalizeGrants(*grants)
		if err != nil {
			return err
		}
	}
	_ = deviceIDs // retained in the signature; grants are authoritative.
	newDeviceIDs := deviceIDsFromGrants(newGrants)
	newPasswordHash := ""
	if password != nil {
		hash, err := bcrypt.GenerateFromPassword([]byte(*password), bcrypt.DefaultCost)
		if err != nil {
			return err
		}
		newPasswordHash = string(hash)
	}
	if role == nil {
		role = &u.Role
	}
	if expiresAt == nil {
		expiresAt = &u.ExpiresAt
	}
	if newPasswordHash == "" {
		newPasswordHash = ""
		_ = r.db.QueryRow("SELECT password_hash FROM users WHERE username = ?", username).Scan(&newPasswordHash)
	}
	rawDevices, _ := json.Marshal(newDeviceIDs)
	rawGrants, _ := json.Marshal(newGrants)
	_, err = r.db.Exec("UPDATE users SET password_hash = ?, role = ?, expires_at = ?, device_ids = ?, grants = ? WHERE username = ?",
		newPasswordHash, *role, formatTime(*expiresAt), string(rawDevices), string(rawGrants), username)
	return err
}

func (r *Registry) DeleteUser(username string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	u, err := r.getUserLocked(username)
	if err != nil {
		return errors.New("user not found")
	}
	if u.Role == "admin" {
		admins, err := r.adminCountLocked()
		if err != nil {
			return err
		}
		if admins <= 1 {
			return errors.New("cannot delete the last admin")
		}
	}
	res, err := r.db.Exec("DELETE FROM users WHERE username = ?", username)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errors.New("user not found")
	}
	return nil
}

// TransferOwnerTo makes target the single admin owner and demotes the current
// owner to operator in one transaction.
func (r *Registry) TransferOwnerTo(target string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	var owner string
	if err := r.db.QueryRow("SELECT username FROM users WHERE role = 'admin' ORDER BY id LIMIT 1").Scan(&owner); err != nil {
		return errors.New("no owner account exists")
	}
	if owner == target {
		return errors.New("target is already the owner")
	}
	if _, err := r.getUserLocked(target); err != nil {
		return errors.New("user not found")
	}
	tx, err := r.db.Begin()
	if err != nil {
		return err
	}
	if _, err := tx.Exec("UPDATE users SET role = 'operator' WHERE username = ?", owner); err != nil {
		_ = tx.Rollback()
		return err
	}
	if _, err := tx.Exec("UPDATE users SET role = 'admin' WHERE username = ?", target); err != nil {
		_ = tx.Rollback()
		return err
	}
	return tx.Commit()
}

func sessionTokenHash(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

// SaveSession persists a console session so server restarts do not sign out
// mobile and desktop clients. Only the token hash is stored.
func (r *Registry) SaveSession(token, username string, expiresAt time.Time) error {
	now := time.Now().UTC()
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec(`INSERT INTO sessions (token_hash, username, expires_at, created_at, last_seen_at)
		VALUES (?, ?, ?, ?, ?)
		ON CONFLICT(token_hash) DO UPDATE SET username = excluded.username, expires_at = excluded.expires_at, last_seen_at = excluded.last_seen_at`,
		sessionTokenHash(token), username, expiresAt.UTC().Format(time.RFC3339Nano), now.Format(time.RFC3339Nano), now.Format(time.RFC3339Nano))
	return err
}

// GetSession looks up a persisted session by raw token.
func (r *Registry) GetSession(token string) (string, time.Time, bool, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var username, expires string
	err := r.db.QueryRow("SELECT username, expires_at FROM sessions WHERE token_hash = ?", sessionTokenHash(token)).Scan(&username, &expires)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return "", time.Time{}, false, nil
		}
		return "", time.Time{}, false, err
	}
	expiresAt, parseErr := time.Parse(time.RFC3339Nano, expires)
	if parseErr != nil {
		return "", time.Time{}, false, parseErr
	}
	return username, expiresAt, true, nil
}

func (r *Registry) TouchSession(token string, expiresAt time.Time) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("UPDATE sessions SET expires_at = ?, last_seen_at = ? WHERE token_hash = ?",
		expiresAt.UTC().Format(time.RFC3339Nano), time.Now().UTC().Format(time.RFC3339Nano), sessionTokenHash(token))
	return err
}

func (r *Registry) DeleteSession(token string) error {
	hash := sessionTokenHash(token)
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("DELETE FROM sessions WHERE token_hash = ?", hash)
	return err
}

func (r *Registry) DeleteSessionsForUser(username string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("DELETE FROM sessions WHERE username = ?", username)
	return err
}

func (r *Registry) CleanupExpiredSessions(now time.Time) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("DELETE FROM sessions WHERE expires_at <= ?", now.UTC().Format(time.RFC3339Nano))
	return err
}

func formatTime(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.Format(time.RFC3339Nano)
}

// Upsert registers metadata for a device and returns the stored record.
func (r *Registry) Upsert(id, name, hostname, osName, arch string, ips []string, version string) (*Device, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	now := time.Now()
	lanIPs, err := json.Marshal(ips)
	if err != nil {
		return nil, err
	}

	var existingName, existingGroup string
	err = r.db.QueryRow("SELECT name, group_name FROM devices WHERE id = ?", id).Scan(&existingName, &existingGroup)
	switch {
	case errors.Is(err, sql.ErrNoRows):
		_, err = r.db.Exec(`
			INSERT INTO devices (id, name, hostname, os, arch, lan_ips, group_name, created_at, last_seen, online, version, update_state)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, 'idle')`,
			id, name, hostname, osName, arch, string(lanIPs), "", now.Format(time.RFC3339Nano), now.Format(time.RFC3339Nano), version,
		)
		if err != nil {
			return nil, err
		}
	case err != nil:
		return nil, err
	default:
		// Inventory names are managed in the console. A reconnect may refresh
		// host metadata but must not overwrite an operator's rename.
		if existingName != "" {
			name = existingName
		}
		_, err = r.db.Exec(`
			UPDATE devices
			SET name = ?, hostname = ?, os = ?, arch = ?, lan_ips = ?, last_seen = ?, online = 1, version = ?
			WHERE id = ?`,
			name, hostname, osName, arch, string(lanIPs), now.Format(time.RFC3339Nano), version, id,
		)
		if err != nil {
			return nil, err
		}
	}
	d, err := r.getLocked(id)
	if err != nil {
		return nil, err
	}
	return &d, nil
}

// SetOnline updates liveness for a device.
func (r *Registry) SetOnline(id string, online bool) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	now := time.Now().Format(time.RFC3339Nano)
	_, err := r.db.Exec("UPDATE devices SET online = ?, last_seen = ? WHERE id = ?", boolInt(online), now, id)
	return err
}

func (r *Registry) SetVersion(id, version string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("UPDATE devices SET version = ? WHERE id = ?", version, id)
	return err
}

func (r *Registry) SetUpdateService(id, service string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("UPDATE devices SET update_service = ? WHERE id = ?", service, id)
	return err
}

// SetUpdateState records the last known controlled-update state for a device.
func (r *Registry) SetUpdateState(id, state, targetVersion, detail, service string) error {
	if state == "" {
		state = "idle"
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec(
		"UPDATE devices SET update_state = ?, update_version = ?, update_error = ?, update_service = ? WHERE id = ?",
		state, targetVersion, detail, service, id,
	)
	return err
}

// Get returns a copy of one device.
func (r *Registry) Get(id string) (Device, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	d, err := r.getLocked(id)
	if err != nil {
		return Device{}, false
	}
	return d, true
}

// List returns all devices sorted by name.
func (r *Registry) List() []Device {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query(`
		SELECT id, name, hostname, os, arch, lan_ips, group_name, forward_policy, created_at, last_seen, online, version, update_state, update_error, update_version, update_service
		FROM devices
		ORDER BY name COLLATE NOCASE`)
	if err != nil {
		return []Device{}
	}
	defer func() { _ = rows.Close() }()

	out := make([]Device, 0)
	for rows.Next() {
		d, err := scanDevice(rows)
		if err != nil {
			continue
		}
		out = append(out, d)
	}
	return out
}

// Rename updates the user-facing name of a device.
func (r *Registry) Rename(id, name string) error {
	if name == "" {
		return errors.New("name cannot be empty")
	}
	return r.updateField(id, "name", name)
}

// SetGroup assigns a device to a group.
func (r *Registry) SetGroup(id, group string) error {
	return r.updateField(id, "group_name", group)
}

// SetForwardPolicy switches a device between "any" and "restricted" forwarding.
func (r *Registry) SetForwardPolicy(id, policy string) error {
	if !ValidForwardPolicy(policy) {
		return errors.New("forward policy must be 'any' or 'restricted'")
	}
	return r.updateField(id, "forward_policy", policy)
}

// ForwardAllowed reports whether source may reach target:port. A device with the
// default "any" policy may reach anything; a "restricted" device needs a grant
// whose target matches (or is "*") and whose port range covers port. An unknown
// source fails closed.
func (r *Registry) ForwardAllowed(source, target string, port int) bool {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var policy string
	if err := r.db.QueryRow("SELECT forward_policy FROM devices WHERE id = ?", source).Scan(&policy); err != nil {
		return false
	}
	if policy != ForwardPolicyRestricted {
		return true
	}
	var count int
	err := r.db.QueryRow(`SELECT COUNT(*) FROM forward_grants
		WHERE source_device = ? AND (target_device = ? OR target_device = '*')
		AND port_min <= ? AND port_max >= ?`, source, target, port, port).Scan(&count)
	return err == nil && count > 0
}

// ListForwardPolicies returns every device with its policy and grant count.
func (r *Registry) ListForwardPolicies() []ForwardPolicyRecord {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query(`SELECT d.id, d.name, d.forward_policy, COUNT(g.source_device)
		FROM devices d LEFT JOIN forward_grants g ON g.source_device = d.id
		GROUP BY d.id, d.name, d.forward_policy
		ORDER BY d.name COLLATE NOCASE`)
	if err != nil {
		return []ForwardPolicyRecord{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]ForwardPolicyRecord, 0)
	for rows.Next() {
		var rec ForwardPolicyRecord
		if err := rows.Scan(&rec.DeviceID, &rec.Name, &rec.ForwardPolicy, &rec.GrantCount); err != nil {
			continue
		}
		if rec.ForwardPolicy == "" {
			rec.ForwardPolicy = ForwardPolicyAny
		}
		out = append(out, rec)
	}
	return out
}

// AddForwardGrant records a grant for a restricted source device. Re-adding an
// identical grant is a no-op. Target may be a device id or "*" for any device.
func (r *Registry) AddForwardGrant(source, target string, portMin, portMax int) error {
	if source == "" || target == "" {
		return errors.New("source and target devices are required")
	}
	if portMin <= 0 || portMax > 65535 || portMin > portMax {
		return fmt.Errorf("invalid port range %d-%d", portMin, portMax)
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	var exists int
	if err := r.db.QueryRow("SELECT COUNT(*) FROM devices WHERE id = ?", source).Scan(&exists); err != nil {
		return err
	}
	if exists == 0 {
		return errors.New("source device not found")
	}
	_, err := r.db.Exec(`INSERT INTO forward_grants (source_device, target_device, port_min, port_max, created_at)
		VALUES (?, ?, ?, ?, ?)
		ON CONFLICT(source_device, target_device, port_min, port_max) DO NOTHING`,
		source, target, portMin, portMax, time.Now().UTC().Format(time.RFC3339Nano))
	return err
}

// ListForwardGrants returns every grant ordered by source, target, and port.
func (r *Registry) ListForwardGrants() []ForwardGrant {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.listForwardGrantsLocked("")
}

// ListForwardGrantsFor returns the grants that apply to one source device.
func (r *Registry) ListForwardGrantsFor(source string) []ForwardGrant {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.listForwardGrantsLocked(source)
}

func (r *Registry) listForwardGrantsLocked(source string) []ForwardGrant {
	query := `SELECT source_device, target_device, port_min, port_max, created_at FROM forward_grants`
	args := []any{}
	if source != "" {
		query += " WHERE source_device = ?"
		args = append(args, source)
	}
	query += " ORDER BY source_device, target_device, port_min, port_max"
	rows, err := r.db.Query(query, args...)
	if err != nil {
		return []ForwardGrant{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]ForwardGrant, 0)
	for rows.Next() {
		var g ForwardGrant
		var created string
		if err := rows.Scan(&g.SourceDevice, &g.TargetDevice, &g.PortMin, &g.PortMax, &created); err != nil {
			continue
		}
		g.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
		out = append(out, g)
	}
	return out
}

// GetForwardGrant returns one exact grant.
func (r *Registry) GetForwardGrant(source, target string, portMin, portMax int) (ForwardGrant, bool) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var g ForwardGrant
	var created string
	err := r.db.QueryRow(`SELECT source_device, target_device, port_min, port_max, created_at
		FROM forward_grants WHERE source_device = ? AND target_device = ? AND port_min = ? AND port_max = ?`,
		source, target, portMin, portMax).
		Scan(&g.SourceDevice, &g.TargetDevice, &g.PortMin, &g.PortMax, &created)
	if err != nil {
		return ForwardGrant{}, false
	}
	g.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
	return g, true
}

// DeleteForwardGrant removes one exact grant.
func (r *Registry) DeleteForwardGrant(source, target string, portMin, portMax int) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	res, err := r.db.Exec("DELETE FROM forward_grants WHERE source_device = ? AND target_device = ? AND port_min = ? AND port_max = ?",
		source, target, portMin, portMax)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errors.New("grant not found")
	}
	return nil
}

func (r *Registry) updateField(id, column, value string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	res, err := r.db.Exec("UPDATE devices SET "+column+" = ? WHERE id = ?", value, id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errors.New("device not found")
	}
	return nil
}

// Delete removes a device from the catalog.
func (r *Registry) Delete(id string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	res, err := r.db.Exec("DELETE FROM devices WHERE id = ?", id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errors.New("device not found")
	}
	return nil
}

// CreateDeviceKey issues a per-device credential and returns the plaintext
// token exactly once.
func (r *Registry) CreateDeviceKey(name string, ttl time.Duration) (DeviceKey, error) {
	now := time.Now()
	idBytes := make([]byte, 8)
	if _, err := rand.Read(idBytes); err != nil {
		return DeviceKey{}, err
	}
	deviceID := "dev-" + hex.EncodeToString(idBytes)
	tokenBytes := make([]byte, 24)
	if _, err := rand.Read(tokenBytes); err != nil {
		return DeviceKey{}, err
	}
	token := hex.EncodeToString(tokenBytes)
	hash := hashToken(token)
	expires := ""
	expiresTime := time.Time{}
	if ttl > 0 {
		expiresTime = now.Add(ttl)
		expires = expiresTime.Format(time.RFC3339Nano)
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("INSERT INTO device_keys (device_id, token_hash, name, created_at, expires_at) VALUES (?, ?, ?, ?, ?)",
		deviceID, hash, name, now.Format(time.RFC3339Nano), expires)
	if err != nil {
		return DeviceKey{}, err
	}
	return DeviceKey{DeviceID: deviceID, Name: name, CreatedAt: now, ExpiresAt: expiresTime, Token: token}, nil
}

// ValidateDeviceKey checks a device id and token pair.
func (r *Registry) ValidateDeviceKey(deviceID, token string) bool {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var stored, expires string
	err := r.db.QueryRow("SELECT token_hash, expires_at FROM device_keys WHERE device_id = ?", deviceID).Scan(&stored, &expires)
	if err != nil {
		return false
	}
	if expires != "" {
		expiresTime, err := time.Parse(time.RFC3339Nano, expires)
		if err != nil || time.Now().After(expiresTime) {
			return false
		}
	}
	return subtle.ConstantTimeCompare([]byte(stored), []byte(hashToken(token))) == 1
}

// ListDeviceKeys returns all issued device credentials.
func (r *Registry) ListDeviceKeys() []DeviceKey {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query("SELECT device_id, name, created_at, expires_at FROM device_keys ORDER BY created_at DESC")
	if err != nil {
		return []DeviceKey{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]DeviceKey, 0)
	for rows.Next() {
		var k DeviceKey
		var created, expires string
		if err := rows.Scan(&k.DeviceID, &k.Name, &created, &expires); err != nil {
			continue
		}
		k.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
		k.ExpiresAt, _ = time.Parse(time.RFC3339Nano, expires)
		out = append(out, k)
	}
	return out
}

// RotateDeviceKey issues a fresh token for an existing device.
func (r *Registry) RotateDeviceKey(deviceID string, ttl time.Duration) (DeviceKey, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	var name, created string
	if err := r.db.QueryRow("SELECT name, created_at FROM device_keys WHERE device_id = ?", deviceID).Scan(&name, &created); err != nil {
		return DeviceKey{}, err
	}
	tokenBytes := make([]byte, 24)
	if _, err := rand.Read(tokenBytes); err != nil {
		return DeviceKey{}, err
	}
	token := hex.EncodeToString(tokenBytes)
	expires := ""
	expiresTime := time.Time{}
	if ttl > 0 {
		expiresTime = time.Now().Add(ttl)
		expires = expiresTime.Format(time.RFC3339Nano)
	}
	if _, err := r.db.Exec("UPDATE device_keys SET token_hash = ?, expires_at = ? WHERE device_id = ?", hashToken(token), expires, deviceID); err != nil {
		return DeviceKey{}, err
	}
	createdAt, _ := time.Parse(time.RFC3339Nano, created)
	return DeviceKey{DeviceID: deviceID, Name: name, CreatedAt: createdAt, ExpiresAt: expiresTime, Token: token}, nil
}

// CreateInvite issues a one-time enrollment code.
func (r *Registry) CreateInvite(name string, ttl time.Duration) (Invite, error) {
	now := time.Now()
	b := make([]byte, 6)
	if _, err := rand.Read(b); err != nil {
		return Invite{}, err
	}
	code := "inv-" + hex.EncodeToString(b)
	expires := now.Add(ttl)
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("INSERT INTO invite_codes (code, name, expires_at, created_at) VALUES (?, ?, ?, ?)",
		code, name, expires.Format(time.RFC3339Nano), now.Format(time.RFC3339Nano))
	if err != nil {
		return Invite{}, err
	}
	return Invite{Code: code, Name: name, ExpiresAt: expires, CreatedAt: now}, nil
}

// ValidateInvite checks an enrollment code.
func (r *Registry) ValidateInvite(code string) (Invite, error) {
	r.mu.RLock()
	defer r.mu.RUnlock()
	var inv Invite
	var expires, created string
	if err := r.db.QueryRow("SELECT code, name, expires_at, created_at FROM invite_codes WHERE code = ?", code).Scan(&inv.Code, &inv.Name, &expires, &created); err != nil {
		return Invite{}, errors.New("invalid invite code")
	}
	inv.ExpiresAt, _ = time.Parse(time.RFC3339Nano, expires)
	inv.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
	if time.Now().After(inv.ExpiresAt) {
		return Invite{}, errors.New("invite code expired")
	}
	return inv, nil
}

// UseInvite consumes a one-time enrollment code.
func (r *Registry) UseInvite(code string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	res, err := r.db.Exec("DELETE FROM invite_codes WHERE code = ?", code)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errors.New("invite code not found")
	}
	return nil
}

// ListInvites returns all outstanding enrollment codes.
func (r *Registry) ListInvites() []Invite {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query("SELECT code, name, expires_at, created_at FROM invite_codes ORDER BY created_at DESC")
	if err != nil {
		return []Invite{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]Invite, 0)
	for rows.Next() {
		var inv Invite
		var expires, created string
		if err := rows.Scan(&inv.Code, &inv.Name, &expires, &created); err != nil {
			continue
		}
		inv.ExpiresAt, _ = time.Parse(time.RFC3339Nano, expires)
		inv.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
		out = append(out, inv)
	}
	return out
}

// RevokeDeviceKey removes a device credential.
func (r *Registry) RevokeDeviceKey(deviceID string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	res, err := r.db.Exec("DELETE FROM device_keys WHERE device_id = ?", deviceID)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return errors.New("device key not found")
	}
	return nil
}

// RecordAudit appends a security-relevant event.
func (r *Registry) RecordAudit(actor, action, target, detail string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	_, err := r.db.Exec("INSERT INTO audit_log (actor, action, target, detail, created_at) VALUES (?, ?, ?, ?, ?)",
		actor, action, target, detail, time.Now().Format(time.RFC3339Nano))
	return err
}

// ListAudit returns the most recent audit entries.
func (r *Registry) ListAudit(limit int) []AuditEntry {
	if limit <= 0 || limit > 200 {
		limit = 50
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query("SELECT id, actor, action, target, detail, created_at FROM audit_log ORDER BY id DESC LIMIT ?", limit)
	if err != nil {
		return []AuditEntry{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]AuditEntry, 0)
	for rows.Next() {
		var e AuditEntry
		var created string
		if err := rows.Scan(&e.ID, &e.Actor, &e.Action, &e.Target, &e.Detail, &created); err != nil {
			continue
		}
		e.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
		out = append(out, e)
	}
	return out
}

// Groups returns the distinct device groups.
func (r *Registry) Groups() []string {
	r.mu.RLock()
	defer r.mu.RUnlock()
	rows, err := r.db.Query("SELECT DISTINCT group_name FROM devices WHERE group_name != '' ORDER BY group_name COLLATE NOCASE")
	if err != nil {
		return []string{}
	}
	defer func() { _ = rows.Close() }()
	out := make([]string, 0)
	for rows.Next() {
		var g string
		if err := rows.Scan(&g); err != nil {
			continue
		}
		out = append(out, g)
	}
	return out
}

func (r *Registry) getLocked(id string) (Device, error) {
	row := r.db.QueryRow(`
		SELECT id, name, hostname, os, arch, lan_ips, group_name, forward_policy, created_at, last_seen, online, version, update_state, update_error, update_version, update_service
		FROM devices
		WHERE id = ?`, id)
	return scanDevice(row)
}

func scanDevice(row rowScanner) (Device, error) {
	var d Device
	var lanIPs, created, lastSeen string
	var online int
	if err := row.Scan(&d.ID, &d.Name, &d.Hostname, &d.OS, &d.Arch, &lanIPs, &d.Group, &d.ForwardPolicy, &created, &lastSeen, &online, &d.Version, &d.UpdateState, &d.UpdateError, &d.UpdateVersion, &d.UpdateService); err != nil {
		return Device{}, err
	}
	_ = json.Unmarshal([]byte(lanIPs), &d.LANIPs)
	d.CreatedAt, _ = time.Parse(time.RFC3339Nano, created)
	d.LastSeen, _ = time.Parse(time.RFC3339Nano, lastSeen)
	d.Online = online == 1
	if d.ForwardPolicy == "" {
		d.ForwardPolicy = ForwardPolicyAny
	}
	return d, nil
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func boolInt(v bool) int {
	if v {
		return 1
	}
	return 0
}
