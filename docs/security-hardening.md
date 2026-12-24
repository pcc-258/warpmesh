# WarpMesh Security Hardening Design

## 0. Scenario

One owner (admin), several personal devices, one self-hosted VPS used for
development and later production control of PCs and physical things (router,
lock, car, AC). The danger is not only a stolen password: a leaked session on a
phone, a compromised control agent token, or a stolen laptop must not silently
unlock a door or reboot a router. At the same time, development needs a fast
path where enforcement can be disabled for debugging.

The design therefore separates four questions:

1. **Who is logged in?** (identity)
2. **Which physical device holds the control grant?** (device whitelist)
3. **Is this exact action approved right now?** (argument-bound step-up)
4. **Does the behaviour look abnormal?** (explainable risk score)

## 1. Security profiles

`internal/trust/policy.go` defines `Profile`, `Settings` and `Evaluator`.

| Capability | dev | balanced | hardened |
| --- | --- | --- | --- |
| Password admin login | allowed | allowed for read-only | passkey/device-bound only for admin |
| Control device whitelist | off | monitor | **enforce**, requires `owner-control` scope |
| Device-bound session for control | no | yes | yes |
| Step-up for `confirm` | no | fresh biometric ≤5min | fresh biometric ≤2min |
| Step-up for `sensitive` | no | biometric + questions on risk | biometric + questions on elevated risk + approver device |
| Security questions | optional/off | on elevated risk | on elevated risk + recovery |
| Risk engine | off | score + extra step-up ≥40, deny ≥80 | extra ≥35, deny ≥75 |
| Control grant TTL | none | 60min | 15min, renewed by biometric |
| New device cooling period | none | 1h | 24h before sensitive actions |
| Recovery codes | generated | 10 hashed codes | 10 hashed codes + local break-glass |

`DefaultSettings(ProfileDev)` is the **current development default**: enforcement
is off and a banner/UI badge must show `SECURITY: DEV (OFF)`. The code path is
identical; only policy evaluation changes.

### Ratchet rule

`CanChangeProfile(current, next, viaLocal)`:

- dev → balanced/hardened: allowed from authenticated owner session.
- balanced → hardened: allowed.
- hardened/balanced → dev: **only local break-glass** (SSH/provider console on
  the VPS, or a signed local CLI command on the server host). A stolen web
  session cannot simply turn security off.
- For day-to-day debugging keep the instance on `dev`; use a separate VPS/test
  database for staging `hardened`, or run
  `warpmesh-server security profile dev --local` on the server host.

Settings are granular (`Settings` JSON) as well as profile-based, so a user can
turn on only the whitelist first, keep questions off, and enable each control as
it suits them.

## 2. Device-bound control whitelist

A login session is not the same as a control grant.

- Each trusted phone/laptop generates a non-exportable signing key:
  - iOS/macOS: Secure Enclave P-256 via Keychain / LocalAuthentication.
  - Android: Android Keystore StrongBox/TEE P-256 with BiometricPrompt.
- Enrollment:
  1. Already trusted device shows a one-time QR (120s TTL, single use).
  2. New device creates its key and signs the enrollment nonce.
  3. Server records `ControlDevice{publicKey, platform, attestation, scopes}` as
     `pending`, with `CoolingUntil`.
  4. Existing trusted device (or local break-glass) approves it to `trusted`.
- Every control API request carries a device signature:
  ```
  X-WarpMesh-Device: <device id>
  X-WarpMesh-Timestamp: <unix seconds>
  X-WarpMesh-Nonce: <random 128-bit, single use>
  X-WarpMesh-Signature: base64(sign(
     method + "\n" + path + "\n" + sha256(body) + "\n" + timestamp + "\n" + nonce))
  ```
  Server enforces ±120s clock skew, nonce cache, device status and scope.
- Revoking a device is instant: status `revoked` plus a per-owner
  `device_epoch` bump invalidates all sessions and step-up tickets for that key.
- Only devices with `owner-control` get control; a device may be `approver`
  without general control (useful for a phone that only approves sensitive
  actions).

## 3. Passkeys / biometrics

- Primary admin credential in hardened mode is a **WebAuthn passkey** with
  `userVerification: required`; platform authenticators use Face ID / Touch ID /
  Android fingerprint. Passkey login already proves possession + local
  biometric presence; server stores credential public key and counter.
- Fallback: hardware security key (FIDO2) for recovery/backup.
- Password remains as a low-risk / development credential and for initial
  enrollment, hashed with Argon2id; it never grants control under hardened mode.
- **Biometrics never leave the device.** Native apps call LocalAuthentication /
  BiometricPrompt to unlock the hardware-backed key and sign a server challenge.
  Server verifies signature only; no face/fingerprint template is sent or stored.
- Passkey registration/enrollment requires an already trusted device or local
  break-glass, never password alone.

## 4. Step-up for exact actions

Control Agent action flow:

1. Agent produces an `InvokeRequest{thingId, capability, args}`.
2. Server computes `ArgsHash = SHA-256(canonical(capability, args))`.
3. If risk tier needs step-up, server creates a pending approval:
   - target device = whitelisted approver (phone), capability, args preview,
     risk score, reason.
4. Owner's phone shows a native approval sheet: “允许在 Front Door 上执行
   lock.unlock？argsHash=ab12…”。Owner confirms with Face ID/fingerprint.
5. Device signs the action hash; server issues a single-use `StepUpTicket`
   bound to session + device + capability + argsHash, short TTL (≤120s).
6. Any argument change invalidates the ticket. Used tickets are burned.
7. `things.Gateway.Invoke` evaluates `Evaluator.Evaluate(...)` at both relay
   and gateway; gateway only executes after local checks.

Sensitive actions under elevated risk additionally require security questions
(`QuestionsPassed` on the ticket) or a second trusted approver device. Locks and
vehicles can use `prepare → confirm → execute` with expiry and idempotency keys.

## 5. Security questions

- Setup: owner defines 6–10 questions and answers; server stores Argon2id hashes
  (per-answer random salt), not plaintext. Answers are normalized (trim,
  case-fold) and never logged.
- Use: **not** a primary login factor. Used only for:
  - elevated-risk sensitive actions (e.g. risk ≥ extra threshold),
  - recovery when the primary phone is lost,
  - optional extra factor for new device approval.
- Asking policy: random subset `QuestionCount` (default 2), no repeated question
  in a row, attempt limit 5/15min, generic failure messages, audit event with
  question IDs only. Answers can be rotated by owner after login with biometric.
- Because answers are knowledge, they never override a hard-deny signal or
  replace device-bound biometric for normal sensitive actions.

## 6. Risk / behaviour engine

`internal/trust/risk.go` implements transparent additive scoring (0–100).

Signals and default weights:

| Signal | Weight |
| --- | --- |
| new device | +25 |
| IP change | +12 |
| geo velocity | +35 |
| failed attempts (each, max 10) | +3 |
| unusual hour | +8 |
| unusual capability | +18 |
| unusual thing | +12 |
| high request rate | +18 |
| proxy/VPS/Tor exit | +15 |
| concurrent sessions | +10 |
| recovery code used | +20 |

Hard-deny signals (never bypassed by questions): token replay, invalid device
signature, revoked key, remote downgrade attempt, control from non-whitelisted
device.

Thresholds (hardened): risk ≥35 → extra questions for sensitive actions; ≥75 →
deny. Balanced: ≥40 / ≥80.

Response ladder:

1. log + baseline update (safe read)
2. require fresh biometric step-up
3. narrow token scope / shorten control grant
4. temporary cooldown / require questions
5. revoke session/device and notify owner
6. lock control plane to read-only; local break-glass remains available

The engine is explainable: every decision returns reasons and signal names.
Baselines are per owner/device (usual IP/ASN, usual hours, capabilities used).
Anomaly detection can start rule-based and later add statistical/ML scoring
without changing policy/authorization call sites.

## 7. Recovery and avoiding lockout

Self-hosted single-owner systems must not become bricks when a phone is lost.

- At enrollment generate 10 single-use recovery codes; store hashes only, show
  once. A code alone allows recovery of **read-only + security-question flow**
  after a cooling period (hardened: 15 min notification + 30 min delay), then
  enrolls a new device.
- Recommended setup: two trusted devices (primary phone + Mac) with `approver`
  scope; losing one still leaves the other.
- Local break-glass command on the VPS via SSH/provider console:
  ```
  warpmesh-server security break-glass --local --reason "phone lost"
  ```
  It requires filesystem/root access, resets profile to dev or starts a
  time-boxed recovery window, revokes all sessions/keys, emits audit + owner
  notification, and cannot be called through the HTTP API.
- No SMS/email-only recovery (SIM swap/email takeover). Security questions and
  recovery code are offline factors.
- Rate limits: 5 failed factors → 15min cooldown; 3 recovery failures → lock
  recovery until local break-glass.

## 8. Control Agent separation

The Control Agent is its own actor, never the owner.

- Agent token: short-lived (e.g. 15min), scoped to `control-agent` role,
  cannot enroll devices, change security settings, read recovery material or
  modify policy.
- Safe reads may proceed within the session grant.
- `confirm` actions: user sees an approval request on the trusted phone; phone
  signs `ArgsHash`; agent receives only an `InvokeResult`, not reusable keys.
- `sensitive` actions: biometric approval on approver device + risk policy;
  agent cannot self-approve even if its token is stolen.
- If agent/gateway is offline or policy denies, agent must report exactly why
  (decision reasons) rather than retrying with different arguments.

## 9. Data model

```text
principals(id, name, role, password_hash, created_at, security_profile, device_epoch)
webauthn_credentials(id, principal, credential_id, public_key, sign_count, transports, created_at, last_used_at)
control_devices(id, principal, name, platform, public_key, status, scopes_json, attested, cooling_until, last_seen_at, revoked_at)
security_questions(id, principal, question, answer_hash, salt, updated_at)
recovery_codes(id, principal, code_hash, used_at)
sessions(id, principal, device_id, assurance, control, issued_at, expires_at, last_step_up_at)
step_up_tickets(id, session_id, device_id, method, capability, args_hash, questions_passed, issued_at, expires_at, used_at)
risk_events(id, principal, device_id, signal, weight, score, created_at)
security_settings(id, json, updated_by, updated_at)  -- audit history separate
audit_log(id, actor, action, target, detail, created_at)
```

Non-secret fields may be read by the registry; hashes and public keys never go
to the Control Agent or UI except safe metadata (device name, last seen).

## 10. API surface

```text
POST /api/security/enroll/qr                  trusted device creates one-time QR
POST /api/security/enroll/complete            new device signs nonce + pubkey + attestation
POST /api/security/devices/{id}/approve       trusted/approver device
POST /api/security/devices/{id}/revoke        trusted device / local break-glass
GET  /api/security/devices                    list status/scopes/lastSeen
POST /api/auth/passkey/register/options|verify
POST /api/auth/passkey/login/options|verify
POST /api/security/step-up/request            agent requests approval for argsHash
POST /api/security/step-up/approve            approver device signs challenge
POST /api/security/step-up/verify             biometric or questions verification
GET  /api/security/risk/events                explainable risk history
GET/PATCH /api/security/settings              guarded by profile ratchet + step-up
POST /api/security/recovery/redeem            recovery code + questions flow
```

## 11. Phased rollout

**Phase 0 (now)** — `internal/trust` types/evaluator/risk tests exist; server
still uses current password login when profile is `dev`. Add a visible
`DEV SECURITY OFF` indicator and `/api/security/settings`.

**Phase 1 (balanced)** — passkeys/WebAuthn, trusted-device signing key + QR
enrollment, control whitelist in monitor mode, step-up tickets for sensitive
actions, recovery codes. Existing password/debug path stays.

**Phase 2 (hardened)** — enforce whitelist, fresh biometric for confirm,
questions on elevated risk, control grant TTL, risk engine enabled, local
break-glass CLI, agent approval flow with signed args hash, full audit UI.

**Phase 3** — optional attestation (App Attest / Play Integrity / Secure
Enclave key attestation), push approval with number matching, statistical
behaviour baseline, per-thing policy presets (door lock requires approver device
+ presence scope; router reboot confirm; media safe).

## 12. Mapping to existing code

- `internal/trust/policy.go`: profile settings, device trust, evaluator,
  step-up ticket, risk threshold decisions, profile ratchet.
- `internal/trust/risk.go`: explainable risk score.
- `internal/things/policy.go`: Consents and args-bound invocation for Things;
  extend `Consent` with `StepUpID`, `Assurance`, `RiskScore`.
- `internal/server/auth.go`: add WebAuthn/device-signature verification in front
  of existing bearer/cookie authentication; keep dev bypass only for `dev`.
- `internal/node` and native/Flutter clients: generate and use hardware-backed
  device keys, biometric prompt, approval UI.
