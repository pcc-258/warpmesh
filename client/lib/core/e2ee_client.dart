import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// App-layer payload encryption for relayed sessions.
/// Ephemeral X25519 per WebSocket session + HKDF-SHA256 + AES-256-GCM.
class E2EEClient {
  E2EEClient._(this._key, this.publicKey);

  final SecretKey _key;
  final String publicKey;

  static final _x25519 = X25519();
  static final _aes = AesGcm.with256bits();

  static Future<E2EEClient?> create(String? deviceKeyBase64) async {
    if (deviceKeyBase64 == null || deviceKeyBase64.isEmpty) return null;
    try {
      final peerRaw = base64Decode(deviceKeyBase64);
      final peerKey = SimplePublicKey(peerRaw, type: KeyPairType.x25519);
      final local = await _x25519.newKeyPair();
      final shared = await _x25519.sharedSecretKey(keyPair: local, remotePublicKey: peerKey);
      final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
      final key = await hkdf.deriveKey(
        secretKey: shared,
        nonce: utf8.encode('warpmesh-e2ee-v1'),
        info: utf8.encode('warpmesh-payload-aes256gcm'),
      );
      final pub = await local.extractPublicKey();
      return E2EEClient._(key, base64Encode(pub.bytes));
    } catch (_) {
      return null;
    }
  }

  Future<String?> encryptBase64(String plaintext) async {
    try {
      final box = await _aes.encrypt(utf8.encode(plaintext), secretKey: _key);
      return base64Encode(box.concatenation());
    } catch (_) {
      return null;
    }
  }

  Future<String?> encryptBytes(Uint8List plaintext) async {
    try {
      final box = await _aes.encrypt(plaintext, secretKey: _key);
      return base64Encode(box.concatenation());
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> decryptBase64(String data) async {
    try {
      final raw = base64Decode(data);
      final box = SecretBox.fromConcatenation(
        raw,
        nonceLength: 12,
        macLength: 16,
      );
      final clear = await _aes.decrypt(box, secretKey: _key);
      return Uint8List.fromList(clear);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> payloadFields(String plaintext) async {
    final enc = await encryptBase64(plaintext);
    if (enc == null) return {'data': plaintext, 'e2eePub': publicKey};
    return {'data': enc, 'encrypted': true, 'e2eePub': publicKey};
  }
}

/// Returns plaintext bytes for an incoming session payload, decrypting when
/// `encrypted` is true and falling back to base64 plaintext for older nodes.
Future<Uint8List?> openSessionPayload(
  E2EEClient? e2ee,
  Map<String, dynamic> message,
) async {
  final raw = message['data'];
  if (raw is! String || raw.isEmpty) return null;
  if (message['encrypted'] == true) {
    return e2ee?.decryptBase64(raw);
  }
  return base64Decode(raw);
}
