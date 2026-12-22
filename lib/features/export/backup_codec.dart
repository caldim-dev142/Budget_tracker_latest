import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';

/// Password-protected backup file ("CALBK1").
///
/// Layout: magic (6 bytes) + iterations (4 bytes) + salt (16 bytes), then
/// AES-256-GCM(nonce 12 + data + tag 16). The key comes from the passphrase
/// with PBKDF2-HMAC-SHA256. The header is authenticated, so changing it makes
/// decryption fail. A wrong passphrase and a damaged file look the same on
/// purpose.
const backupMagic = 'CALBK1';
const backupDefaultIterations = 100000;
const _maxIterations = 1000000;
const _saltLength = 16;
const _nonceLength = 12;
const _macLength = 16;
const _headerLength = 6 + 4 + _saltLength;

class BackupError implements Exception {
  const BackupError(this.message);
  final String message;
  @override
  String toString() => message;
}

Future<SecretKey> _deriveKey(String passphrase, List<int> salt, int iterations) {
  final pbkdf2 = Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: iterations, bits: 256);
  return pbkdf2.deriveKeyFromPassword(password: passphrase, nonce: salt);
}

Future<Uint8List> encryptBackup(
  Uint8List plain,
  String passphrase, {
  int iterations = backupDefaultIterations,
  Random? random,
}) async {
  if (passphrase.length < 8) throw const BackupError('Use a passphrase of at least 8 characters.');
  final rng = random ?? Random.secure();
  final salt = Uint8List.fromList(List<int>.generate(_saltLength, (_) => rng.nextInt(256)));
  final header = BytesBuilder()
    ..add(ascii.encode(backupMagic))
    ..add((ByteData(4)..setUint32(0, iterations)).buffer.asUint8List())
    ..add(salt);
  final headerBytes = header.toBytes();

  final key = await _deriveKey(passphrase, salt, iterations);
  final box = await AesGcm.with256bits().encrypt(plain, secretKey: key, aad: headerBytes);
  return Uint8List.fromList([...headerBytes, ...box.concatenation()]);
}

Future<Uint8List> decryptBackup(Uint8List file, String passphrase) async {
  const bad = BackupError('Wrong passphrase, or this is not a CalBudget backup file.');
  if (file.length < _headerLength + _nonceLength + _macLength) throw bad;
  if (ascii.decode(file.sublist(0, 6), allowInvalid: true) != backupMagic) throw bad;
  final iterations = ByteData.sublistView(file, 6, 10).getUint32(0);
  if (iterations < 1 || iterations > _maxIterations) throw bad;
  final salt = file.sublist(10, _headerLength);
  final headerBytes = file.sublist(0, _headerLength);
  try {
    final key = await _deriveKey(passphrase, salt, iterations);
    final box = SecretBox.fromConcatenation(
      file.sublist(_headerLength),
      nonceLength: _nonceLength,
      macLength: _macLength,
    );
    final clear = await AesGcm.with256bits().decrypt(box, secretKey: key, aad: headerBytes);
    return Uint8List.fromList(clear);
  } catch (_) {
    throw bad;
  }
}

/// Packs named files into one zip.
Uint8List packBackup(Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((name, bytes) => archive.addFile(ArchiveFile(name, bytes.length, bytes)));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// Reads a zip made by [packBackup]. Only plain names are accepted, so a
/// crafted file cannot write outside the folders the app chooses.
Map<String, Uint8List> unpackBackup(Uint8List zip) {
  final out = <String, Uint8List>{};
  try {
    for (final f in ZipDecoder().decodeBytes(zip)) {
      if (!f.isFile) continue;
      final name = f.name;
      if (name.contains('..') || name.startsWith('/') || name.contains('\\')) continue;
      out[name] = Uint8List.fromList(f.content as List<int>);
    }
  } catch (_) {
    throw const BackupError('The backup file is damaged.');
  }
  // A real backup always holds files; an empty result means this was not a backup.
  if (out.isEmpty) throw const BackupError('The backup file is damaged.');
  return out;
}
