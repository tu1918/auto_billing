# Android Auto Update Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a signed, HTTPS-backed Android update service, release tool, and Flutter settings/update flow for `flowledger`.

**Architecture:** Nginx terminates HTTPS for `https://jjji.online/updates/`, proxies API/current-manifest requests to a Python server on `127.0.0.1:8080`, and serves uploaded APK files as static content. Release artifacts are gated by HTTP Basic Auth, Ed25519-signed manifests, and SHA-256 validation. The Android client checks manifests, verifies signatures and hashes, downloads only after user confirmation, and invokes the system package installer through a MethodChannel.

**Tech Stack:** Flutter/Dart, Dart `cryptography`, `package_info_plus`, `dart:io`, Kotlin/Android FileProvider, Python 3 standard library, OpenSSL 3 Ed25519, Nginx, systemd.

**Spec:** `/Users/tut/Workspace/auto_billing/docs/superpowers/specs/2026-12-07-android-auto-update-design.md`

## Global Constraints

- Public base URL is exactly `https://jjji.online/updates/`.
- Do not use `update.jjji.online`.
- HTTPS certificate must cover `jjji.online`.
- Backend listens only on `127.0.0.1:8080`.
- Upload credentials must never be embedded in the APK.
- Ed25519 public key embedded in the client is exactly `MCowBQYDK2VwAyEAwLGenetgg6NAJpGccYw79vVNxcEzk6ez13rZDFGy2TQ=`.
- Manifest signature covers all fields except `signature`.
- Canonical JSON is compact UTF-8 JSON with recursively sorted object keys and no whitespace after separators.
- Client only accepts a manifest whose `versionCode` is greater than the installed code.
- APK download and installation require explicit user action.
- Fixed public app id is `online.jjji.flowledger`.
- Fixed APK filename is `app-release.apk`.
- Upload request body limit is 300 MiB.
- `flutter analyze` and `flutter test` must pass before completion.
- Python tests must pass with `python3 -m unittest discover -s test -p '*update*_test.py'`.

---

## File Structure

- `lib/domain/update/canonical_json.dart`: recursive deterministic JSON encoder.
- `lib/domain/update/update_manifest.dart`: manifest model, validation, signature input.
- `lib/domain/update/update_version.dart`: version parsing/comparison.
- `lib/domain/update/update_preferences.dart`: update preference interface and state.
- `lib/infra/update/update_signature.dart`: Ed25519 verification using the embedded public key.
- `lib/infra/update/update_api.dart`: HTTPS manifest source and JSON fetch adapter.
- `lib/infra/update/update_downloader.dart`: streamed APK download and SHA-256 check.
- `lib/infra/update/file_update_preferences.dart`: small JSON preference file.
- `lib/infra/update/package_app_version.dart`: `package_info_plus` adapter.
- `lib/infra/update/update_installer.dart`: Dart MethodChannel client.
- `lib/application/update/update_controller.dart`: update state machine and orchestration.
- `lib/ui/widgets/update_settings_card.dart`: settings card, dialog states, progress.
- `android/app/src/main/kotlin/online/jjji/flowledger/UpdateInstaller.kt`: Android installer channel.
- `android/app/src/main/AndroidManifest.xml`: adds install permission.
- `android/app/src/main/res/xml/file_paths.xml`: exposes only `cache/update/`.
- `server/update_server.py`: authentication, upload validation, manifest publication.
- `server/deploy/flowledger-update.service`: systemd unit.
- `server/deploy/nginx-jjji-online.conf`: Nginx reverse proxy/static configuration.
- `server/deploy/env.example`: documented environment names.
- `tool/release_update.py`: build, canonicalize, sign, upload, publish, verify.
- `docs/deploy/auto-update.md`: server deployment/release runbook.
- `docs/compliance.md`: privacy note for update requests.
- `pubspec.yaml`: adds `cryptography` and `package_info_plus`.

---

### Task 1: Canonical JSON and Version Rules

**Files:**
- Create: `lib/domain/update/canonical_json.dart`
- Create: `lib/domain/update/update_version.dart`
- Test: `test/domain/update_canonical_json_test.dart`
- Test: `test/domain/update_version_test.dart`

**Interfaces:**
- Produces: `String canonicalJson(Object? value)`.
- Produces: `String canonicalUpdateJson(Map<String, dynamic> manifest)`, which removes `signature` before encoding.
- Produces: `VersionParts parsePubspecVersion(String input)`, with `String versionName`, `int versionCode`, and `String directoryName`.

- [ ] **Step 1: Write failing canonical JSON tests**

Create `test/domain/update_canonical_json_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/update/canonical_json.dart';

void main() {
  test('sorts keys recursively and emits compact JSON', () {
    final value = <String, dynamic>{
      'z': <String, dynamic>{'b': 2, 'a': 1},
      'a': <Object>['x', <String, dynamic>{'d': true, 'c': null}],
    };
    expect(canonicalJson(value), '{"a":["x",{"c":null,"d":true}],"z":{"a":1,"b":2}}');
  });

  test('update canonicalization removes signature before encoding', () {
    final manifest = <String, dynamic>{
      'schema': 1,
      'appId': 'online.jjji.flowledger',
      'versionName': '1.0.1',
      'versionCode': 2,
      'signature': 'remove-me',
    };
    expect(
      canonicalUpdateJson(manifest),
      '{"appId":"online.jjji.flowledger","schema":1,"versionCode":2,"versionName":"1.0.1"}',
    );
  });

  test('does not mutate the input manifest', () {
    final manifest = <String, dynamic>{'versionName': '1.0.1', 'signature': 's'};
    canonicalUpdateJson(manifest);
    expect(manifest['signature'], 's');
  });
}
```

- [ ] **Step 2: Run canonical tests and verify failure**

Run: `flutter test test/domain/update_canonical_json_test.dart`  
Expected: FAIL because `canonical_json.dart` does not exist.

- [ ] **Step 3: Implement canonical JSON**

Create `lib/domain/update/canonical_json.dart`:

```dart
import 'dart:convert';

String canonicalUpdateJson(Map<String, dynamic> manifest) {
  final unsigned = Map<String, dynamic>.of(manifest)..remove('signature');
  return canonicalJson(unsigned);
}

String canonicalJson(Object? value) {
  Object? normalize(Object? input) {
    if (input is Map) {
      final keys = input.keys.map((key) => key.toString()).toList()..sort();
      return {
        for (final key in keys) key: normalize(input[key]),
      };
    }
    if (input is List) return input.map(normalize).toList();
    return input;
  }

  return jsonEncode(normalize(value));
}
```

- [ ] **Step 4: Run canonical tests and verify pass**

Run: `flutter test test/domain/update_canonical_json_test.dart`  
Expected: PASS.

- [ ] **Step 5: Write failing version tests**

Create `test/domain/update_version_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/update/update_version.dart';

void main() {
  test('parses pubspec version', () {
    final version = parsePubspecVersion('1.2.3+45');
    expect(version.versionName, '1.2.3');
    expect(version.versionCode, 45);
    expect(version.directoryName, '1.2.3+45');
  });

  test('rejects malformed release versions', () {
    expect(() => parsePubspecVersion('1.2'), throwsArgumentError);
    expect(() => parsePubspecVersion('1.2.3'), throwsArgumentError);
    expect(() => parsePubspecVersion('../1.2.3+1'), throwsArgumentError);
    expect(() => parsePubspecVersion('1.2.3+01'), throwsArgumentError);
  });
}
```

- [ ] **Step 6: Run version tests and verify failure**

Run: `flutter test test/domain/update_version_test.dart`  
Expected: FAIL because `update_version.dart` does not exist.

- [ ] **Step 7: Implement version parsing**

Create `lib/domain/update/update_version.dart`:

```dart
final class VersionParts {
  const VersionParts({required this.versionName, required this.versionCode});
  final String versionName;
  final int versionCode;
  String get directoryName => '$versionName+$versionCode';
}

VersionParts parsePubspecVersion(String input) {
  final pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)\+([1-9]\d*)$');
  final match = pattern.firstMatch(input.trim());
  if (match == null) throw ArgumentError.value(input, 'version', 'expected x.y.z+n');
  return VersionParts(
    versionName: '${match[1]}.${match[2]}.${match[3]}',
    versionCode: int.parse(match[4]!),
  );
}
```

- [ ] **Step 8: Run version tests and verify pass**

Run: `flutter test test/domain/update_version_test.dart`  
Expected: PASS.

- [ ] **Step 9: Commit**

```bash
git add lib/domain/update/canonical_json.dart lib/domain/update/update_version.dart test/domain/update_canonical_json_test.dart test/domain/update_version_test.dart
git commit -m "feat(update): add canonical manifest and version rules"
```

---

### Task 2: Update Manifest Model

**Files:**
- Create: `lib/domain/update/update_manifest.dart`
- Test: `test/domain/update_manifest_test.dart`

**Interfaces:**
- Consumes: `canonicalUpdateJson`.
- Produces: immutable `UpdateManifest` with `int schema`, `String appId`, `String versionName`, `int versionCode`, `DateTime releasedAt`, `String notes`, `String url`, `String sha256`, `int size`, `String signature`.
- Produces: `UpdateManifest.updateManifestFromJson(Object? value)`.
- Produces: `Map<String, dynamic> toJson()`, `Map<String, dynamic> toSignedMap()`.

- [ ] **Step 1: Write failing manifest tests**

Create `test/domain/update_manifest_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/update/update_manifest.dart';

Map<String, dynamic> validManifest() => {
  'schema': 1,
  'appId': 'online.jjji.flowledger',
  'versionName': '1.0.1',
  'versionCode': 2,
  'releasedAt': '2026-12-07T12:00:00.000Z',
  'notes': '修复稳定性问题。',
  'url': '/updates/flowledger/files/1.0.1+2/app-release.apk',
  'sha256': 'a' * 64,
  'size': 50 * 1024 * 1024,
  'signature': 'c2ln',
};

void main() {
  test('parses a valid signed manifest', () {
    final manifest = updateManifestFromJson(validManifest());
    expect(manifest.versionCode, 2);
    expect(manifest.releasedAt.isUtc, isTrue);
    expect(manifest.toJson()['signature'], 'c2ln');
  });

  test('rejects missing, invalid, or signature-bearing unsigned maps', () {
    expect(() => updateManifestFromJson(null), throwsArgumentError);
    for (final key in validManifest().keys) {
      final value = validManifest()..remove(key);
      expect(() => updateManifestFromJson(value), throwsArgumentError);
    }
    expect(() => updateManifestFromJson({...validManifest(), 'schema': 2}), throwsArgumentError);
    expect(() => updateManifestFromJson({...validManifest(), 'appId': 'other'}), throwsArgumentError);
    expect(() => updateManifestFromJson({...validManifest(), 'sha256': 'a' * 63}), throwsArgumentError);
    expect(() => updateManifestFromJson({...validManifest(), 'url': 'https://evil.example/apk'}), throwsArgumentError);
    expect(() => updateManifestFromJson({...validManifest(), 'signature': ''}), throwsArgumentError);
  });

  test('signed map is identical to source for canonicalization', () {
    expect(updateManifestFromJson(validManifest()).toSignedMap(), validManifest());
  });
}
```

- [ ] **Step 2: Run manifest tests and verify failure**

Run: `flutter test test/domain/update_manifest_test.dart`  
Expected: FAIL because `update_manifest.dart` does not exist.

- [ ] **Step 3: Implement manifest model**

Create `lib/domain/update/update_manifest.dart`:

```dart
DateTime _utcDateTime(Object value, String name) {
  final result = DateTime.tryParse(value.toString());
  if (result == null) throw ArgumentError.value(value, name, 'must be ISO-8601');
  return result.toUtc();
}

String _sha256(Object value) {
  final result = value.toString();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(result)) {
    throw ArgumentError.value(value, 'sha256', 'must be lowercase sha-256');
  }
  return result;
}

String _requiredString(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! String || value.trim().isEmpty) {
    throw ArgumentError.value(value, key, 'must be a non-empty string');
  }
  return value;
}

int _requiredPositiveInt(Map<String, dynamic> map, String key) {
  final value = map[key];
  if (value is! int || value < 1) throw ArgumentError.value(value, key, 'must be positive');
  return value;
}

final class UpdateManifest {
  const UpdateManifest({
    required this.schema,
    required this.appId,
    required this.versionName,
    required this.versionCode,
    required this.releasedAt,
    required this.notes,
    required this.url,
    required this.sha256,
    required this.size,
    required this.signature,
  });

  final int schema;
  final String appId;
  final String versionName;
  final int versionCode;
  final DateTime releasedAt;
  final String notes;
  final String url;
  final String sha256;
  final int size;
  final String signature;

  factory UpdateManifest.fromJson(Object? value) {
    if (value is! Map) throw ArgumentError('manifest must be a JSON object');
    final map = value.map((key, item) => MapEntry(key.toString(), item));
    const appId = 'online.jjji.flowledger';
    final versionName = _requiredString(map, 'versionName');
    final versionCode = _requiredPositiveInt(map, 'versionCode');
    final url = _requiredString(map, 'url');
    if (map['schema'] != 1) throw ArgumentError.value(map['schema'], 'schema', 'must be 1');
    if (map['appId'] != appId) throw ArgumentError.value(map['appId'], 'appId', 'unexpected app');
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(versionName)) {
      throw ArgumentError.value(versionName, 'versionName', 'must be x.y.z');
    }
    if (!url.startsWith('/updates/flowledger/files/') ||
        !url.endsWith('/app-release.apk') ||
        url.contains('..') ||
        url.contains('//')) {
      throw ArgumentError.value(url, 'url', 'invalid repository-relative APK path');
    }
    if (!url.startsWith('/updates/flowledger/files/$versionName+$versionCode/')) {
      throw ArgumentError.value(url, 'url', 'path does not match manifest version');
    }
    return UpdateManifest(
      schema: 1,
      appId: appId,
      versionName: versionName,
      versionCode: versionCode,
      releasedAt: _utcDateTime(_requiredString(map, 'releasedAt'), 'releasedAt'),
      notes: _requiredString(map, 'notes'),
      url: url,
      sha256: _sha256(map['sha256']),
      size: _requiredPositiveInt(map, 'size'),
      signature: _requiredString(map, 'signature'),
    );
  }

  Map<String, dynamic> toSignedMap() => {
    'schema': schema,
    'appId': appId,
    'versionName': versionName,
    'versionCode': versionCode,
    'releasedAt': releasedAt.toUtc().toIso8601String(),
    'notes': notes,
    'url': url,
    'sha256': sha256,
    'size': size,
  };

  Map<String, dynamic> toJson() => {...toSignedMap(), 'signature': signature};
}

UpdateManifest updateManifestFromJson(Object? value) => UpdateManifest.fromJson(value);
```

- [ ] **Step 4: Run manifest tests and verify pass**

Run: `flutter test test/domain/update_manifest_test.dart`  
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/domain/update/update_manifest.dart test/domain/update_manifest_test.dart
git commit -m "feat(update): parse signed release manifest"
```

---

### Task 3: Ed25519 Signature Verification and Dependencies

**Files:**
- Modify: `pubspec.yaml`
- Create: `lib/infra/update/update_signature.dart`
- Test: `test/infra/update_signature_test.dart`

**Interfaces:**
- Consumes: `canonicalUpdateJson`.
- Produces: `Future<bool> verifyUpdateManifest(Map<String, dynamic> manifest, {String publicKeyBase64})`.

- [ ] **Step 1: Add dependencies**

In `pubspec.yaml`, under `dependencies:` after `crypto: ^3.0.8`, add:

```yaml
  cryptography: ^2.7.0
  package_info_plus: ^8.3.0
```

Run: `flutter pub get`

- [ ] **Step 2: Write failing signature tests**

Create `test/infra/update_signature_test.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/update/canonical_json.dart';
import 'package:flowledger/infra/update/update_signature.dart';

Map<String, dynamic> unsigned() => {
  'schema': 1,
  'appId': 'online.jjji.flowledger',
  'versionName': '1.0.1',
  'versionCode': 2,
  'releasedAt': '2026-12-07T12:00:00.000Z',
  'notes': 'signed',
  'url': '/updates/flowledger/files/1.0.1+2/app-release.apk',
  'sha256': 'b' * 64,
  'size': 3,
};

Future<(String, String)> testKeyAndSignature() async {
  final algorithm = Ed25519();
  final seed = Uint8List.fromList(List.filled(32, 7));
  final keyPair = await algorithm.newKeyPairFromSeed(seed);
  final publicKey = await keyPair.extractPublicKey();
  final der = <int>[0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00, ...publicKey.bytes];
  final bytes = await algorithm.sign(utf8.encode(canonicalUpdateJson(unsigned())));
  return (base64Encode(der), base64Encode(bytes.bytes));
}

void main() {
  test('accepts a valid signature and rejects tampering', () async {
    final (publicKey, signature) = await testKeyAndSignature();
    final signed = {...unsigned(), 'signature': signature};
    expect(await verifyUpdateManifest(signed, publicKeyBase64: publicKey), isTrue);
    final tampered = {...signed, 'versionCode': 3};
    expect(await verifyUpdateManifest(tampered, publicKeyBase64: publicKey), isFalse);
  });

  test('rejects malformed DER and signature values', () async {
    final (publicKey, signature) = await testKeyAndSignature();
    expect(await verifyUpdateManifest({...unsigned(), 'signature': 'not-base64'}, publicKeyBase64: publicKey), isFalse);
    expect(await verifyUpdateManifest({...unsigned(), 'signature': signature}, publicKeyBase64: 'AAAA'), isFalse);
  });
}
```

- [ ] **Step 3: Run signature tests and verify failure**

Run: `flutter test test/infra/update_signature_test.dart`  
Expected: FAIL because `update_signature.dart` does not exist.

- [ ] **Step 4: Implement verifier**

Create `lib/infra/update/update_signature.dart`:

```dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import '../../domain/update/canonical_json.dart';

const String updatePublicKeyBase64 =
    'MCowBQYDK2VwAyEAwLGenetgg6NAJpGccYw79vVNxcEzk6ez13rZDFGy2TQ=';

Future<bool> verifyUpdateManifest(
  Map<String, dynamic> manifest, {
  String publicKeyBase64 = updatePublicKeyBase64,
}) async {
  try {
    final der = base64Decode(publicKeyBase64);
    // SubjectPublicKeyInfo for Ed25519 is a fixed 12-byte prefix plus 32 key bytes.
    if (der.length != 44 ||
        der[0] != 0x30 || der[1] != 0x2a || der[2] != 0x30 || der[3] != 0x05 ||
        der[4] != 0x06 || der[5] != 0x03 || der[6] != 0x2b || der[7] != 0x65 ||
        der[8] != 0x70 || der[9] != 0x03 || der[10] != 0x21 || der[11] != 0x00) {
      return false;
    }
    final signature = base64Decode(manifest['signature']?.toString() ?? '');
    final publicKey = SimplePublicKey(
      Uint8List.fromList(der.sublist(12)),
      keyPairType: KeyPairType.ed25519,
    );
    final message = utf8.encode(canonicalUpdateJson(manifest));
    return await Ed25519().verify(
      message,
      Signature(Uint8List.fromList(signature), publicKey: publicKey),
    );
  } catch (_) {
    return false;
  }
}
```

- [ ] **Step 5: Run signature tests and verify pass**

Run: `flutter test test/infra/update_signature_test.dart`  
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add pubspec.yaml pubspec.lock lib/infra/update/update_signature.dart test/infra/update_signature_test.dart
git commit -m "feat(update): verify Ed25519 release manifests"
```

---

### Task 4: Update Preferences Store

**Files:**
- Create: `lib/domain/update/update_preferences.dart`
- Create: `lib/infra/update/file_update_preferences.dart`
- Test: `test/infra/file_update_preferences_test.dart`

**Interfaces:**
- Produces: `abstract interface class UpdatePreferencesStore` with `Future<bool> loadAutoCheckEnabled()`, `Future<void> saveAutoCheckEnabled(bool enabled)`, `Future<DateTime?> loadLastCheckAt()`, `Future<void> saveLastCheckAt(DateTime at)`, `Future<int> loadIgnoredVersionCode()`, `Future<void> saveIgnoredVersionCode(int code)`.
- Produces: `FileUpdatePreferences({required Directory directory})`, backed by `update_prefs.json`.

- [ ] **Step 1: Write failing preference tests**

Create `test/infra/file_update_preferences_test.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/infra/update/file_update_preferences.dart';

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('flowledger_update_prefs');
  });

  tearDown(() async => await directory.delete(recursive: true));

  test('returns defaults for missing or damaged files', () async {
    expect(await FileUpdatePreferences(directory: directory).loadAutoCheckEnabled(), isTrue);
    expect(await FileUpdatePreferences(directory: directory).loadLastCheckAt(), isNull);
    expect(await FileUpdatePreferences(directory: directory).loadIgnoredVersionCode(), 0);
    await File('${directory.path}/update_prefs.json').writeAsString('{bad');
    expect(await FileUpdatePreferences(directory: directory).loadAutoCheckEnabled(), isTrue);
  });

  test('round-trips all values atomically without leaving a temporary file', () async {
    final prefs = FileUpdatePreferences(directory: directory);
    final at = DateTime.utc(2026, 12, 7, 8);
    await prefs.saveAutoCheckEnabled(false);
    await prefs.saveLastCheckAt(at);
    await prefs.saveIgnoredVersionCode(9);
    expect(await prefs.loadAutoCheckEnabled(), isFalse);
    expect(await prefs.loadLastCheckAt(), at);
    expect(await prefs.loadIgnoredVersionCode(), 9);
    final raw = jsonDecode(await File('${directory.path}/update_prefs.json').readAsString());
    expect(raw, {'autoCheckEnabled': false, 'lastCheckAt': at.toIso8601String(), 'ignoredVersionCode': 9});
    expect(Directory(directory.path).listSync().whereType<File>().length, 1);
  });
}
```

- [ ] **Step 2: Run preference tests and verify failure**

Run: `flutter test test/infra/file_update_preferences_test.dart`  
Expected: FAIL because the implementation files do not exist.

- [ ] **Step 3: Implement interface and JSON store**

Create `lib/domain/update/update_preferences.dart`:

```dart
abstract interface class UpdatePreferencesStore {
  Future<bool> loadAutoCheckEnabled();
  Future<void> saveAutoCheckEnabled(bool enabled);
  Future<DateTime?> loadLastCheckAt();
  Future<void> saveLastCheckAt(DateTime at);
  Future<int> loadIgnoredVersionCode();
  Future<void> saveIgnoredVersionCode(int code);
}
```

Create `lib/infra/update/file_update_preferences.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import '../../domain/update/update_preferences.dart';

final class FileUpdatePreferences implements UpdatePreferencesStore {
  FileUpdatePreferences({required Directory directory})
    : _file = File('${directory.path}/update_prefs.json');

  final File _file;

  Future<Map<String, dynamic>> _read() async {
    try {
      final value = jsonDecode(await _file.readAsString());
      return value is Map ? value.map((k, v) => MapEntry(k.toString(), v)) : {};
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, dynamic> raw) async {
    final temporary = File('${_file.path}.tmp');
    await temporary.parent.create(recursive: true);
    await temporary.writeAsString(jsonEncode(raw), flush: true);
    await temporary.rename(_file.path);
  }

  @override
  Future<bool> loadAutoCheckEnabled() async => (await _read())['autoCheckEnabled'] is! false;

  @override
  Future<void> saveAutoCheckEnabled(bool enabled) async {
    final raw = await _read()..['autoCheckEnabled'] = enabled;
    await _write(raw);
  }

  @override
  Future<DateTime?> loadLastCheckAt() async {
    final value = (await _read())['lastCheckAt'];
    if (value is! String) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  @override
  Future<void> saveLastCheckAt(DateTime at) async {
    final raw = await _read()..['lastCheckAt'] = at.toUtc().toIso8601String();
    await _write(raw);
  }

  @override
  Future<int> loadIgnoredVersionCode() async {
    final value = (await _read())['ignoredVersionCode'];
    return value is int && value > 0 ? value : 0;
  }

  @override
  Future<void> saveIgnoredVersionCode(int code) async {
    final raw = await _read()..['ignoredVersionCode'] = code < 1 ? 0 : code;
    await _write(raw);
  }
}
```

- [ ] **Step 4: Run preference tests and verify pass**

Run: `flutter test test/infra/file_update_preferences_test.dart`  
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/domain/update/update_preferences.dart lib/infra/update/file_update_preferences.dart test/infra/file_update_preferences_test.dart
git commit -m "feat(update): persist update preferences"
```

---

### Task 5: HTTPS Manifest API

**Files:**
- Create: `lib/infra/update/update_api.dart`
- Test: `test/infra/update_api_test.dart`

**Interfaces:**
- Produces: `typedef FetchJson = Future<Object?> Function(Uri url);`
- Produces: `Future<Object?> httpFetchJson(Uri url)` with a 10-second timeout.
- Produces: `final class UpdateApi { UpdateApi({required Uri baseUrl, FetchJson fetchJson = httpFetchJson, String appId = 'online.jjji.flowledger'}); Future<UpdateManifest?> fetch(); }`
- `fetch()` returns `null` for 404, parses and returns a valid manifest otherwise, and throws `UpdateApiException` for invalid data.

- [ ] **Step 1: Write failing API tests**

Create `test/infra/update_api_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/infra/update/update_api.dart';

Map<String, dynamic> validJson() => {
  'schema': 1,
  'appId': 'online.jjji.flowledger',
  'versionName': '1.0.1',
  'versionCode': 2,
  'releasedAt': '2026-12-07T12:00:00.000Z',
  'notes': 'n',
  'url': '/updates/flowledger/files/1.0.1+2/app-release.apk',
  'sha256': 'c' * 64,
  'size': 1,
  'signature': 's',
};

void main() {
  test('resolves current.json below the configured base path', () async {
    Uri? requested;
    final api = UpdateApi(
      baseUrl: Uri.parse('https://jjji.online/updates/'),
      fetchJson: (url) async {
        requested = url;
        return validJson();
      },
    );
    final manifest = await api.fetch();
    expect(requested, Uri.parse('https://jjji.online/updates/flowledger/current.json'));
    expect(manifest?.versionCode, 2);
  });

  test('maps missing data to null and invalid data to UpdateApiException', () async {
    expect(await UpdateApi(baseUrl: Uri.parse('https://jjji.online/updates/'), fetchJson: (_) async => null).fetch(), isNull);
    expect(
      () async => UpdateApi(baseUrl: Uri.parse('https://jjji.online/updates/'), fetchJson: (_) async => {'bad': true}).fetch(),
      throwsA(isA<UpdateApiException>()),
    );
  });
}
```

- [ ] **Step 2: Run API tests and verify failure**

Run: `flutter test test/infra/update_api_test.dart`  
Expected: FAIL because `update_api.dart` does not exist.

- [ ] **Step 3: Implement manifest source and HTTP adapter**

Create `lib/infra/update/update_api.dart`:

```dart
import 'dart:convert';
import 'dart:io';

import '../../domain/update/update_manifest.dart';

final class UpdateApiException implements Exception {
  const UpdateApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef FetchJson = Future<Object?> Function(Uri url);

Future<Object?> httpFetchJson(Uri url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url).timeout(const Duration(seconds: 10));
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode == 404) return null;
    final body = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) throw UpdateApiException('HTTP ${response.statusCode}');
    return jsonDecode(body);
  } finally {
    client.close();
  }
}

final class UpdateApi {
  UpdateApi({
    required this.baseUrl,
    this.fetchJson = httpFetchJson,
    this.appId = 'online.jjji.flowledger',
  });

  final Uri baseUrl;
  final FetchJson fetchJson;
  final String appId;

  Future<UpdateManifest?> fetch() async {
    final url = baseUrl.resolve('flowledger/current.json');
    Object? decoded;
    try {
      decoded = await fetchJson(url);
    } on UpdateApiException {
      rethrow;
    } catch (error) {
      throw UpdateApiException('更新服务连接失败：$error');
    }
    if (decoded == null) return null;
    final manifest = updateManifestFromJson(decoded);
    if (manifest.appId != appId) throw UpdateApiException('更新清单不属于本应用');
    return manifest;
  }
}
```

- [ ] **Step 4: Run API tests and verify pass**

Run: `flutter test test/infra/update_api_test.dart`  
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/infra/update/update_api.dart test/infra/update_api_test.dart
git commit -m "feat(update): fetch signed update manifest"
```

---

### Task 6: Streamed APK Downloader

**Files:**
- Create: `lib/infra/update/update_downloader.dart`
- Test: `test/infra/update_downloader_test.dart`

**Interfaces:**
- Produces: `typedef OpenContent = Stream<List<int>> Function(Uri url);`
- Produces: `final class UpdateDownloader { UpdateDownloader({OpenContent openContent = httpOpenContent}); Future<File> download({required UpdateManifest manifest, required Uri baseUrl, required Directory cacheDirectory, void Function(int received, int total)? onProgress}); }`
- Output file path is `<cacheDirectory>/app-release.apk`; temporary path is `<cacheDirectory>/app-release.apk.part`.
- Throws `UpdateDownloadException` for HTTP failures, size mismatch, and SHA-256 mismatch.

- [ ] **Step 1: Write failing downloader tests**

Create `test/infra/update_downloader_test.dart`:

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/domain/update/update_manifest.dart';
import 'package:flowledger/infra/update/update_downloader.dart';

UpdateManifest manifestFor(List<int> bytes) => UpdateManifest.fromJson({
  'schema': 1,
  'appId': 'online.jjji.flowledger',
  'versionName': '1.0.1',
  'versionCode': 2,
  'releasedAt': '2026-12-07T12:00:00.000Z',
  'notes': 'n',
  'url': '/updates/flowledger/files/1.0.1+2/app-release.apk',
  'sha256': crypto.sha256.convert(bytes).toString(),
  'size': bytes.length,
  'signature': 's',
});

void main() {
  late Directory cache;

  setUp(() async => cache = await Directory.systemTemp.createTemp('update_download'));
  tearDown(() async => await cache.delete(recursive: true));

  test('streams bytes, reports progress, verifies hash and size', () async {
    final bytes = utf8.encode('APK-BYTES');
    Uri? requested;
    final progress = <int>[];
    final file = await UpdateDownloader(openContent: (url) async* {
      requested = url;
      yield bytes.sublist(0, 4);
      yield bytes.sublist(4);
    }).download(
      manifest: manifestFor(bytes),
      baseUrl: Uri.parse('https://jjji.online/updates/'),
      cacheDirectory: cache,
      onProgress: (_, total) => progress.add(total),
    );
    expect(requested, Uri.parse('https://jjji.online/updates/flowledger/files/1.0.1+2/app-release.apk'));
    expect(await File(file.path).readAsBytes(), bytes);
    expect(progress, [bytes.length]);
    expect(File('${cache.path}/app-release.apk.part').existsSync(), isFalse);
  });

  test('removes temporary file when hash is wrong', () async {
    final manifest = manifestFor(utf8.encode('expected'));
    final downloader = UpdateDownloader(openContent: (_) async* { yield utf8.encode('actual'); });
    await expectLater(
      downloader.download(manifest: manifest, baseUrl: Uri.parse('https://jjji.online/updates/'), cacheDirectory: cache),
      throwsA(isA<UpdateDownloadException>()),
    );
    expect(File('${cache.path}/app-release.apk.part').existsSync(), isFalse);
    expect(File('${cache.path}/app-release.apk').existsSync(), isFalse);
  });
}
```

- [ ] **Step 2: Run downloader tests and verify failure**

Run: `flutter test test/infra/update_downloader_test.dart`  
Expected: FAIL because `update_downloader.dart` does not exist.

- [ ] **Step 3: Implement downloader**

Create `lib/infra/update/update_downloader.dart`:

```dart
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import '../../domain/update/update_manifest.dart';

final class UpdateDownloadException implements Exception {
  const UpdateDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef OpenContent = Stream<List<int>> Function(Uri url);

Stream<List<int>> httpOpenContent(Uri url) async* {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url).timeout(const Duration(seconds: 15));
    final response = await request.close().timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) throw UpdateDownloadException('下载失败：HTTP ${response.statusCode}');
    await for (final chunk in response) {
      yield chunk;
    }
  } on UpdateDownloadException {
    rethrow;
  } catch (error) {
    throw UpdateDownloadException('下载连接失败：$error');
  } finally {
    client.close();
  }
}

final class UpdateDownloader {
  UpdateDownloader({this.openContent = httpOpenContent});

  final OpenContent openContent;

  Future<File> download({
    required UpdateManifest manifest,
    required Uri baseUrl,
    required Directory cacheDirectory,
    void Function(int received, int total)? onProgress,
  }) async {
    final url = baseUrl.resolve(manifest.url);
    await cacheDirectory.create(recursive: true);
    final destination = File('${cacheDirectory.path}/app-release.apk');
    final temporary = File('${destination.path}.part');
    if (await temporary.exists()) await temporary.delete();
    final digest = crypto.Digest();
    var received = 0;
    try {
      final sink = temporary.openWrite();
      try {
        await for (final chunk in openContent(url)) {
          received += chunk.length;
          if (received > manifest.size) throw UpdateDownloadException('下载文件超过清单大小');
          digest.convert(chunk);
          sink.add(chunk);
          onProgress?.call(received, manifest.size);
        }
        await sink.flush();
        await sink.close();
      } catch (_) {
        await sink.close();
        rethrow;
      }
      if (received != manifest.size) throw UpdateDownloadException('下载不完整：$received/${manifest.size}');
      final actualDigest = crypto.sha256.convert(await temporary.readAsBytes()).toString();
      if (actualDigest != manifest.sha256) throw UpdateDownloadException('APK SHA-256 校验失败');
      if (await destination.exists()) await destination.delete();
      await temporary.rename(destination.path);
      return destination;
    } on UpdateDownloadException {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    } catch (error) {
      if (await temporary.exists()) await temporary.delete();
      throw UpdateDownloadException('下载失败：$error');
    }
  }
}
```

- [ ] **Step 4: Run downloader tests and verify pass**

Run: `flutter test test/infra/update_downloader_test.dart`  
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/infra/update/update_downloader.dart test/infra/update_downloader_test.dart
git commit -m "feat(update): stream and verify update APK"
```

---

### Task 7: Update Controller State Machine

**Files:**
- Create: `lib/infra/update/package_app_version.dart`
- Create: `lib/application/update/update_controller.dart`
- Test: `test/application/update_controller_test.dart`

**Interfaces:**
- Produces: `final class AppVersion { const AppVersion({required this.versionName, required this.versionCode}); }`, `abstract interface class AppVersionSource { Future<AppVersion> load(); }`, and `PackageAppVersion`.
- Produces: `enum UpdatePhase { idle, checking, available, upToDate, ignored, downloading, verifying, readyToInstall, failed }`
- Produces: `final class UpdateController extends ChangeNotifier` with constructor dependencies `UpdateApi api`, `AppVersionSource appVersion`, `UpdatePreferencesStore preferences`, `UpdateDownloader downloader`, `Future<bool> Function(Map<String,dynamic>) verifySignature`, `Future<void> Function(String apkPath) install`, `Directory cacheDirectory`.
- Public members: `UpdatePhase phase`, `String? error`, `UpdateManifest? manifest`, `int received`, `int total`, `bool autoCheckEnabled`, `Future<void> loadPreferences()`, `Future<void> checkForUpdate({bool manual = false})`, `Future<void> download()`, `Future<void> install()`, `Future<void> setAutoCheckEnabled(bool enabled)`, `Future<void> ignoreCurrentVersion()`, `bool shouldAutoPrompt()`.

- [ ] **Step 1: Write failing controller tests**

Create `test/application/update_controller_test.dart`:

```dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/update/update_controller.dart';
import 'package:flowledger/domain/update/update_manifest.dart';
import 'package:flowledger/domain/update/update_preferences.dart';
import 'package:flowledger/infra/update/package_app_version.dart';
import 'package:flowledger/infra/update/update_api.dart';
import 'package:flowledger/infra/update/update_downloader.dart';

Map<String, dynamic> manifestJson(int code, {String sha = 'd' * 64}) => {
  'schema': 1,
  'appId': 'online.jjji.flowledger',
  'versionName': '1.0.$code',
  'versionCode': code,
  'releasedAt': '2026-12-07T12:00:00.000Z',
  'notes': 'n',
  'url': '/updates/flowledger/files/1.0.$code+$code/app-release.apk',
  'sha256': sha,
  'size': 4,
  'signature': 's',
};

final class FixedVersion implements AppVersionSource {
  const FixedVersion();
  @override
  Future<AppVersion> load() async => const AppVersion(versionName: '1.0.1', versionCode: 1);
}

final class MemoryPreferences implements UpdatePreferencesStore {
  bool enabled = true;
  DateTime? last;
  int ignored = 0;
  @override
  Future<bool> loadAutoCheckEnabled() async => enabled;
  @override
  Future<void> saveAutoCheckEnabled(bool value) async => enabled = value;
  @override
  Future<DateTime?> loadLastCheckAt() async => last;
  @override
  Future<void> saveLastCheckAt(DateTime value) async => last = value;
  @override
  Future<int> loadIgnoredVersionCode() async => ignored;
  @override
  Future<void> saveIgnoredVersionCode(int value) async => ignored = value;
}

void main() {
  late Directory cache;
  late MemoryPreferences preferences;

  setUp(() async {
    cache = await Directory.systemTemp.createTemp('update_controller');
    preferences = MemoryPreferences();
  });
  tearDown(() async => await cache.delete(recursive: true));

  UpdateController controller({
    Object? json,
    bool signature = true,
    List<int> apkBytes = const [1, 2, 3, 4],
  }) {
    return UpdateController(
      api: UpdateApi(
        baseUrl: Uri.parse('https://jjji.online/updates/'),
        fetchJson: (_) async => json,
      ),
      appVersion: const FixedVersion(),
      preferences: preferences,
      cacheDirectory: cache,
      verifySignature: (_) async => signature,
      downloader: UpdateDownloader(openContent: (_) async* { yield apkBytes; }),
      install: (_) async {},
    );
  }

  test('manual check verifies signature and detects a newer version', () async {
    final update = controller(json: manifestJson(2));
    await update.checkForUpdate(manual: true);
    expect(update.phase, UpdatePhase.available);
    expect(preferences.last, isNotNull);
  });

  test('invalid signature is silent during automatic check and manual check fails', () async {
    final automatic = controller(json: manifestJson(2), signature: false);
    await automatic.checkForUpdate();
    expect(automatic.phase, UpdatePhase.upToDate);
    expect(automatic.error, isNull);
    final manual = controller(json: manifestJson(2), signature: false);
    await manual.checkForUpdate(manual: true);
    expect(manual.phase, UpdatePhase.failed);
  });

  test('ignored and non-newer versions do not auto prompt', () async {
    preferences.ignored = 2;
    final ignored = controller(json: manifestJson(2));
    await ignored.checkForUpdate();
    expect(ignored.shouldAutoPrompt(), isFalse);
    final old = controller(json: manifestJson(1));
    await old.checkForUpdate();
    expect(old.phase, UpdatePhase.upToDate);
  });

  test('download verifies APK then becomes ready', () async {
    final update = controller(json: manifestJson(2));
    await update.checkForUpdate(manual: true);
    await update.download();
    expect(update.phase, UpdatePhase.readyToInstall);
    expect(File('${cache.path}/app-release.apk').existsSync(), isTrue);
  });

  test('disabled auto check does not contact update API', () async {
    preferences.enabled = false;
    var requested = false;
    final update = UpdateController(
      api: UpdateApi(baseUrl: Uri.parse('https://jjji.online/updates/'), fetchJson: (_) async { requested = true; return manifestJson(2); }),
      appVersion: const FixedVersion(),
      preferences: preferences,
      cacheDirectory: cache,
      verifySignature: (_) async => true,
      downloader: UpdateDownloader(openContent: (_) async* {}),
      install: (_) async {},
    );
    await update.checkForUpdate();
    expect(requested, isFalse);
  });
}
```

- [ ] **Step 2: Run controller tests and verify failure**

Run: `flutter test test/application/update_controller_test.dart`  
Expected: FAIL because controller and version adapter do not exist.

- [ ] **Step 3: Implement package version adapter**

Create `lib/infra/update/package_app_version.dart`:

```dart
import 'package:package_info_plus/package_info_plus.dart';

final class AppVersion {
  const AppVersion({required this.versionName, required this.versionCode});
  final String versionName;
  final int versionCode;
}

abstract interface class AppVersionSource {
  Future<AppVersion> load();
}

final class PackageAppVersion implements AppVersionSource {
  const PackageAppVersion();

  @override
  Future<AppVersion> load() async {
    final info = await PackageInfo.fromPlatform();
    return AppVersion(versionName: info.version, versionCode: int.parse(info.buildNumber));
  }
}
```

- [ ] **Step 4: Implement controller**

Create `lib/application/update/update_controller.dart`:

```dart
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../domain/update/update_manifest.dart';
import '../../domain/update/update_preferences.dart';
import '../../infra/update/package_app_version.dart';
import '../../infra/update/update_api.dart';
import '../../infra/update/update_downloader.dart';

enum UpdatePhase { idle, checking, available, upToDate, ignored, downloading, verifying, readyToInstall, failed }

final class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.api,
    required this.appVersion,
    required this.preferences,
    required this.cacheDirectory,
    required Future<bool> Function(Map<String, dynamic> manifest) verifySignature,
    required this.downloader,
    required Future<void> Function(String apkPath) install,
  }) : _verifySignature = verifySignature,
       _install = install;

  final UpdateApi api;
  final AppVersionSource appVersion;
  final UpdatePreferencesStore preferences;
  final Directory cacheDirectory;
  final UpdateDownloader downloader;
  final Future<bool> Function(Map<String, dynamic> manifest) _verifySignature;
  final Future<void> Function(String apkPath) _install;

  UpdatePhase _phase = UpdatePhase.idle;
  String? _error;
  UpdateManifest? _manifest;
  int _received = 0;
  int _total = 0;
  bool _autoCheckEnabled = true;
  File? _apk;

  UpdatePhase get phase => _phase;
  String? get error => _error;
  UpdateManifest? get manifest => _manifest;
  int get received => _received;
  int get total => _total;
  bool get autoCheckEnabled => _autoCheckEnabled;

  void _transition(UpdatePhase phase) {
    _phase = phase;
    notifyListeners();
  }

  Future<void> loadPreferences() async {
    _autoCheckEnabled = await preferences.loadAutoCheckEnabled();
    notifyListeners();
  }

  Future<void> setAutoCheckEnabled(bool enabled) async {
    _autoCheckEnabled = enabled;
    notifyListeners();
    await preferences.saveAutoCheckEnabled(enabled);
  }

  Future<void> ignoreCurrentVersion() async {
    final code = _manifest?.versionCode;
    if (code == null) return;
    await preferences.saveIgnoredVersionCode(code);
    _phase = UpdatePhase.ignored;
    notifyListeners();
  }

  bool shouldAutoPrompt() =>
      _phase == UpdatePhase.available &&
      _manifest != null &&
      _manifest!.versionCode > (await _ignoredVersionCode());

  Future<int> _ignoredVersionCode() => preferences.loadIgnoredVersionCode();

  Future<void> checkForUpdate({bool manual = false}) async {
    _error = null;
    if (!manual && !_autoCheckEnabled) {
      _phase = UpdatePhase.upToDate;
      notifyListeners();
      return;
    }
    _transition(UpdatePhase.checking);
    try {
      if (!manual) {
        final last = await preferences.loadLastCheckAt();
        if (last != null && DateTime.now().toUtc().difference(last) < const Duration(hours: 24)) {
          _phase = UpdatePhase.idle;
          notifyListeners();
          return;
        }
      }
      final version = await appVersion.load();
      final manifest = await api.fetch();
      await preferences.saveLastCheckAt(DateTime.now().toUtc());
      if (manifest == null || manifest.versionCode <= version.versionCode) {
        _manifest = null;
        _transition(UpdatePhase.upToDate);
        return;
      }
      if (!await _verifySignature(manifest.toJson())) {
        throw const UpdateApiException('更新清单签名校验失败');
      }
      _manifest = manifest;
      final ignored = await preferences.loadIgnoredVersionCode();
      _transition(manifest.versionCode <= ignored ? UpdatePhase.ignored : UpdatePhase.available);
    } catch (error) {
      _error = '$error';
      _transition(UpdatePhase.failed);
    }
  }

  Future<void> download() async {
    final manifest = _manifest;
    if (manifest == null || _phase == UpdatePhase.downloading || _phase == UpdatePhase.verifying) return;
    _received = 0;
    _total = manifest.size;
    _transition(UpdatePhase.downloading);
    try {
      _apk = await downloader.download(
        manifest: manifest,
        baseUrl: api.baseUrl,
        cacheDirectory: cacheDirectory,
        onProgress: (received, total) {
          _received = received;
          _total = total;
          notifyListeners();
        },
      );
      _transition(UpdatePhase.verifying);
      final bytes = await _apk!.readAsBytes();
      final signatureValid = await _verifySignature(manifest.toJson());
      if (!signatureValid) throw const UpdateApiException('更新清单签名校验失败');
      if (bytes.length != manifest.size) throw const UpdateApiException('APK 大小校验失败');
      _transition(UpdatePhase.readyToInstall);
    } catch (error) {
      try {
        await File('${cacheDirectory.path}/app-release.apk.part').delete();
        await File('${cacheDirectory.path}/app-release.apk').delete();
      } catch (_) {}
      _apk = null;
      _error = '$error';
      _transition(UpdatePhase.failed);
    }
  }

  Future<void> install() async {
    final apk = _apk;
    if (apk == null || _phase != UpdatePhase.readyToInstall) return;
    try {
      await _install(apk.path);
    } catch (error) {
      _error = '$error';
      _transition(UpdatePhase.failed);
    }
  }
}
```

Note: `shouldAutoPrompt` currently contains an invalid `await` in a non-async method. Implement the final method as:

```dart
Future<bool> shouldAutoPrompt() async {
  final code = _manifest?.versionCode;
  if (_phase != UpdatePhase.available || code == null) return false;
  return code > await preferences.loadIgnoredVersionCode();
}
```

Do not retain the synchronous version shown above. Test call sites must use `await update.shouldAutoPrompt()`.

- [ ] **Step 5: Run controller tests and verify pass**

Run: `flutter test test/application/update_controller_test.dart`  
Expected: PASS. Update ignored test assertions to `expect(await ignored.shouldAutoPrompt(), isFalse)`.

- [ ] **Step 6: Commit**

```bash
git add lib/infra/update/package_app_version.dart lib/application/update/update_controller.dart test/application/update_controller_test.dart
git commit -m "feat(update): orchestrate check and download states"
```

---

### Task 8: Android Installer and Settings UI

**Files:**
- Create: `android/app/src/main/kotlin/online/jjji/flowledger/UpdateInstaller.kt`
- Create: `lib/infra/update/update_installer.dart`
- Create: `lib/ui/widgets/update_settings_card.dart`
- Modify: `android/app/src/main/AndroidManifest.xml`
- Modify: `android/app/src/main/kotlin/online/jjji/flowledger/MainActivity.kt`
- Modify: `android/app/src/main/res/xml/file_paths.xml`
- Test: `test/ui/update_settings_card_test.dart`

**Interfaces:**
- Consumes: `UpdateController`.
- Produces: MethodChannel `online.jjji.flowledger/update_installer`, methods `install(String apkPath)` and `openInstallPermissionSettings()`.
- Produces: `final class MethodChannelUpdateInstaller { MethodChannelUpdateInstaller({MethodChannel? channel}); Future<void> install(String apkPath); Future<void> openInstallPermissionSettings(); }`
- Produces: `final class UpdateSettingsCard extends StatelessWidget { const UpdateSettingsCard({super.key, required this.controller}); }`

- [ ] **Step 1: Add permission and FileProvider path**

In `AndroidManifest.xml`, after `POST_NOTIFICATIONS`, add:

```xml
<!-- 用户确认后从自有服务器下载 release APK，并交给系统安装器。 -->
<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />
```

Replace `file_paths.xml` with:

```xml
<paths>
    <!-- 分享诊断时只暴露 cache/share，不暴露账本与采集队列。 -->
    <cache-path name="share" path="share/" />
    <!-- 自动更新只暴露用户确认下载后的单个 APK 所在目录。 -->
    <cache-path name="update" path="update/" />
</paths>
```

- [ ] **Step 2: Add Kotlin installer channel**

Create `UpdateInstaller.kt`:

```kotlin
package online.jjji.flowledger

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

object UpdateInstaller {
    private const val CHANNEL = "online.jjji.flowledger/update_installer"

    fun register(activity: MainActivity, messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "install" -> install(activity, call.argument<String>("path"), result)
                "openInstallPermissionSettings" -> openSettings(activity, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun install(activity: MainActivity, path: String?, result: MethodChannel.Result) {
        if (path == null) {
            result.error("invalid_arguments", "path is required", null)
            return
        }
        try {
            val apk = File(path)
            if (!apk.isFile) {
                result.error("not_found", "APK does not exist", null)
                return
            }
            val uri = FileProvider.getUriForFile(
                activity,
                "${activity.packageName}.fileprovider",
                apk,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            result.error("install_failed", error.message, null)
        }
    }

    private fun openSettings(activity: MainActivity, result: MethodChannel.Result) {
        try {
            val packageName = activity.packageName
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName"))
            }
            activity.startActivity(intent)
            result.success(true)
        } catch (error: Exception) {
            result.error("settings_failed", error.message, null)
        }
    }
}
```

In `MainActivity.configureFlutterEngine`, immediately after `super.configureFlutterEngine(flutterEngine)`, add:

```kotlin
UpdateInstaller.register(this, flutterEngine.dartExecutor.binaryMessenger)
```

- [ ] **Step 3: Write failing Dart installer and UI tests**

Create `test/ui/update_settings_card_test.dart`:

```dart
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/application/update/update_controller.dart';
import 'package:flowledger/domain/update/update_preferences.dart';
import 'package:flowledger/infra/update/package_app_version.dart';
import 'package:flowledger/infra/update/update_api.dart';
import 'package:flowledger/infra/update/update_downloader.dart';
import 'package:flowledger/ui/widgets/update_settings_card.dart';

final class NoApi implements UpdateApi {
  @override
  Uri get baseUrl => Uri.parse('https://jjji.online/updates/');
  @override
  String get appId => 'online.jjji.flowledger';
  @override
  Future<UpdateManifest?> fetch() async => null;
}

final class FixedVersion implements AppVersionSource {
  @override
  Future<AppVersion> load() async => const AppVersion(versionName: '1.0.0', versionCode: 1);
}

final class MemoryPreferences implements UpdatePreferencesStore {
  bool enabled = true;
  @override
  Future<bool> loadAutoCheckEnabled() async => enabled;
  @override
  Future<void> saveAutoCheckEnabled(bool value) async => enabled = value;
  @override
  Future<DateTime?> loadLastCheckAt() async => null;
  @override
  Future<void> saveLastCheckAt(DateTime value) async {}
  @override
  Future<int> loadIgnoredVersionCode() async => 0;
  @override
  Future<void> saveIgnoredVersionCode(int value) async {}
}

void main() {
  late Directory cache;

  setUp(() async => cache = await Directory.systemTemp.createTemp('update_ui'));
  tearDown(() async => await cache.delete(recursive: true));

  testWidgets('renders auto-check switch and manual check result', (tester) async {
    final controller = UpdateController(
      api: NoApi(),
      appVersion: const FixedVersion(),
      preferences: MemoryPreferences(),
      cacheDirectory: cache,
      verifySignature: (_) async => true,
      downloader: UpdateDownloader(openContent: (_) async* {}),
      install: (_) async {},
    );
    await controller.loadPreferences();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: UpdateSettingsCard(controller: controller))));
    expect(find.text('自动检查更新'), findsOneWidget);
    expect(find.byType(Switch), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(controller.autoCheckEnabled, isFalse);
  });
}
```

Note: If `UpdateApi` is a final class, extract the small interface in Task 5 as `abstract interface class UpdateManifestSource { Future<UpdateManifest?> fetch(); Uri get baseUrl; }`, make `UpdateApi implements UpdateManifestSource`, and type the controller property as `UpdateManifestSource`. Use this interface in all preceding signatures.

- [ ] **Step 4: Implement Dart installer and UI**

Create `lib/infra/update/update_installer.dart`:

```dart
import 'package:flutter/services.dart';

final class MethodChannelUpdateInstaller {
  MethodChannelUpdateInstaller({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('online.jjji.flowledger/update_installer');

  final MethodChannel _channel;

  Future<void> install(String apkPath) async {
    await _channel.invokeMethod<void>('install', {'path': apkPath});
  }

  Future<void> openInstallPermissionSettings() async {
    await _channel.invokeMethod<void>('openInstallPermissionSettings');
  }
}
```

Create `lib/ui/widgets/update_settings_card.dart` with a `ListenableBuilder` around `controller`, a `LedgerGlassCard`, title `检查更新`, current version subtitle, a `Switch` for auto-check, and buttons for manual check/download/install. On install failure, call `openInstallPermissionSettings` once and show `SnackBar('请在系统设置中允许安装未知应用')`. Use exact test keys `ValueKey('update-auto-check')`, `ValueKey('update-check-button')`, `ValueKey('update-download-button')`, and `ValueKey('update-install-button')`.

- [ ] **Step 5: Run UI tests and verify pass**

Run: `flutter test test/ui/update_settings_card_test.dart`  
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add android/app/src/main/AndroidManifest.xml android/app/src/main/kotlin/online/jjji/flowledger/UpdateInstaller.kt android/app/src/main/kotlin/online/jjji/flowledger/MainActivity.kt android/app/src/main/res/xml/file_paths.xml lib/infra/update/update_installer.dart lib/ui/widgets/update_settings_card.dart test/ui/update_settings_card_test.dart
git commit -m "feat(update): add Android installer and settings card"
```

---

### Task 9: Bootstrap and Settings Integration

**Files:**
- Modify: `lib/app/bootstrap.dart`
- Modify: `lib/app/app.dart`
- Modify: `lib/ui/pages/home_page.dart`
- Modify: `lib/ui/pages/settings_page.dart`
- Modify: `lib/ui/widgets/update_settings_card.dart` if dialog hosting needs app-level context.
- Test: `test/ui/settings_update_integration_test.dart`

**Interfaces:**
- Consumes: all update components from Tasks 4–8.
- Produces: `BootData.updateController`, typed `UpdateController?`.
- Settings page accepts `UpdateController? updateController` and renders `UpdateSettingsCard` only on Android.

- [ ] **Step 1: Write failing integration test**

Create `test/ui/settings_update_integration_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flowledger/ui/pages/settings_page.dart';

void main() {
  testWidgets('Android settings includes update card when controller exists', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SettingsPage(
            opCount: 0,
            dataDirectory: '/tmp',
            device: _NoDevice(),
            updateController: null,
            showAppBar: false,
          ),
        ),
      ),
    );
    expect(find.text('检查更新'), findsOneWidget);
  });
}

class _NoDevice implements dynamic {}
```

Before running, update the temporary `_NoDevice` to use the real `DeviceBridge` interface and implement every required member with `noSuchMethod`. The final test must not use `implements dynamic`.

- [ ] **Step 2: Wire BootData and settings**

In `bootstrap.dart`, after preferences and local directories are created, construct:

```dart
final updateController = UpdateController(
  api: UpdateApi(baseUrl: Uri.parse('https://jjji.online/updates/')),
  appVersion: const PackageAppVersion(),
  preferences: FileUpdatePreferences(directory: support),
  cacheDirectory: Directory('${support.path}/update'),
  verifySignature: (manifest) => verifyUpdateManifest(manifest),
  downloader: const UpdateDownloader(),
  install: MethodChannelUpdateInstaller().install,
);
await updateController.loadPreferences();
await updateController.cleanupStaleDownload();
```

Add `cleanupStaleDownload()` to controller: delete both `app-release.apk` and `app-release.apk.part` when no `readyToInstall` state is active; call it only from bootstrap. Add `updateController` to `BootData`.

In `app.dart`, pass `data.updateController` through to `SettingsPage`. In `home_page.dart`, forward the same controller to the existing `SettingsPage` constructor. In `settings_page.dart`, add `final UpdateController? updateController;` and, when `Platform.isAndroid && updateController != null`, insert `UpdateSettingsCard(controller: updateController!)` immediately before the `_SectionHeader('本地数据')` card.

After privacy consent is accepted, call `updateController?.checkForUpdate()`; before calling, the controller must observe `loadAutoCheckEnabled()`, the 24-hour interval, and ignored-version rules. On automatic failure, do not surface an error.

- [ ] **Step 3: Run integration test**

Run: `flutter test test/ui/settings_update_integration_test.dart`  
Expected: PASS.

- [ ] **Step 4: Run full Flutter gate**

Run: `flutter analyze && flutter test`  
Expected: both PASS.

- [ ] **Step 5: Commit**

```bash
git add lib/app/bootstrap.dart lib/app/app.dart lib/ui/pages/home_page.dart lib/ui/pages/settings_page.dart lib/ui/widgets/update_settings_card.dart lib/application/update/update_controller.dart test/ui/settings_update_integration_test.dart
git commit -m "feat(update): expose update controls in settings"
```

---

### Task 10: Python Update Server Authentication and Storage Skeleton

**Files:**
- Create: `server/update_server.py`
- Create: `server/update_server_test.py`
- Create: `server/deploy/env.example`

**Interfaces:**
- Produces: `class UpdateConfig` with `username`, `password`, `public_key_der`, `data_dir`, `listen`, `max_upload_bytes`.
- Produces: `class UpdateStore` with `stage_apk(version, reader, expected_sha256, max_bytes)`, `publish_manifest(manifest)`, `read_current()`, `open_apk(version)`.
- Produces: `constant_time_equals(left, right)`.
- Produces: `class UpdateHandler(BaseHTTPRequestHandler)` and `run_update_server(config)`.

- [ ] **Step 1: Write failing auth/storage tests**

Create `server/update_server_test.py`:

```python
import tempfile
import unittest
from pathlib import Path

from server.update_server import constant_time_equals, UpdateConfig, UpdateStore

class UpdateStoreTest(unittest.TestCase):
    def test_constant_time_auth_comparison(self):
        self.assertTrue(constant_time_equals("user", "user"))
        self.assertFalse(constant_time_equals("user", "attacker"))

    def test_store_rejects_invalid_version_paths(self):
        with tempfile.TemporaryDirectory() as root:
            store = UpdateStore(Path(root))
            for version in ["../evil", "1.0+1", "a/b", ""]:
                with self.assertRaises(ValueError):
                    store.validate_version(version)

    def test_store_reads_missing_current_as_none(self):
        with tempfile.TemporaryDirectory() as root:
            self.assertIsNone(UpdateStore(Path(root)).read_current())

if __name__ == "__main__":
    unittest.main()
```

- [ ] **Step 2: Run tests and verify failure**

Run: `python3 -m unittest -v server/update_server_test.py`  
Expected: FAIL because `server/update_server.py` does not exist.

- [ ] **Step 3: Implement server primitives**

Create `server/update_server.py` with constants and functions:

```python
APP_ID = "online.jjji.flowledger"
VERSION_PATTERN = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\+(0|[1-9]\d*)$")
MAX_UPLOAD_BYTES = 300 * 1024 * 1024

def constant_time_equals(left: str, right: str) -> bool:
    return hmac.compare_digest(left.encode("utf-8"), right.encode("utf-8"))
```

`UpdateStore.validate_version` must match `VERSION_PATTERN`, reject `.`/`..`, and return the validated string. `read_current()` reads `current.json` and returns `None` on `FileNotFoundError`; malformed JSON raises `ManifestError`. All writes use a unique `.tmp` file and `os.replace`.

`UpdateConfig.from_env()` reads `UPDATE_USERNAME`, `UPDATE_PASSWORD`, `UPDATE_PUBLIC_KEY`, `UPDATE_DATA_DIR`, `FLOWLEDGER_UPDATE_LISTEN`, and rejects missing values or malformed base64 DER public keys.

- [ ] **Step 4: Run server primitive tests and verify pass**

Run: `python3 -m unittest -v server/update_server_test.py`  
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/update_server.py server/update_server_test.py server/deploy/env.example
git commit -m "feat(update): add private release server primitives"
```

---

### Task 11: Upload and Publish HTTP Endpoints

**Files:**
- Modify: `server/update_server.py`
- Modify: `server/update_server_test.py`
- Create: `server/openssl_manifest.py`

**Interfaces:**
- Produces: `canonical_json_bytes(manifest: dict) -> bytes`, which removes `signature`, recursively sorts keys, and emits compact UTF-8.
- Produces: `verify_ed25519(public_key_der: bytes, canonical: bytes, signature: bytes) -> bool` using OpenSSL subprocess.
- Produces: HTTP methods on `UpdateHandler`:
  - `GET /updates/flowledger/current.json`
  - `GET /updates/flowledger/files/{version}/app-release.apk`
  - `PUT /updates/api/releases/{version}/apk`
  - `POST /updates/api/releases/{version}/manifest`
- API methods return 401 without valid Basic Auth.
- APK upload requires `X-Flowledger-SHA256`, streams to `staging/`, verifies hash/size, then atomically moves to `files/{version}/app-release.apk`.
- Manifest publication verifies schema/appId/version path/signature, then APK existence/hash/size, then atomically writes `current.json`.

- [ ] **Step 1: Write failing HTTP endpoint tests**

Add `server/http_update_server_test.py` using `http.client.HTTPConnection` against `ThreadingHTTPServer` on port `0`. For each test, create a temporary data dir and call `run_update_server(config, serve_forever=False)` to obtain the bound port. Include these cases with full request/response assertions:

```python
def test_public_current_is_404_without_basic_auth(self):
    status, body = self.get("/updates/flowledger/current.json")
    self.assertEqual(status, 404)
    self.assertEqual(body["error"], "not_published")

def test_upload_requires_auth(self):
    status, body = self.put("/updates/api/releases/1.0.1+2/apk", b"APK", {})
    self.assertEqual(status, 401)
    self.assertEqual(body["error"], "unauthorized")

def test_apk_hash_mismatch_is_rejected(self):
    status, body = self.put_apk("1.0.1+2", b"actual", "f" * 64)
    self.assertEqual(status, 400)
    self.assertEqual(body["error"], "sha256_mismatch")
```

Add helpers `get`, `put`, `post`, `put_apk`, `basic_headers`, and `self.config` in `setUp`. Use OpenSSL to generate a temporary Ed25519 key pair:

```bash
openssl genpkey -algorithm ED25519 -out private.pem
openssl pkey -in private.pem -pubout -outform DER -out public.der
```

The Python test helper converts `public.der` to base64 for config and retains the private key to sign canonical bytes through the same subprocess command used by the release tool.

- [ ] **Step 2: Run endpoint tests and verify failure**

Run: `python3 -m unittest -v server/http_update_server_test.py`  
Expected: FAIL because routes are not implemented.

- [ ] **Step 3: Implement canonicalization and OpenSSL signing helpers**

Create `server/openssl_manifest.py`:

```python
import base64
import json
import subprocess
import tempfile
from pathlib import Path

def canonical_json_bytes(manifest: dict) -> bytes:
    def normalize(value):
        if isinstance(value, dict):
            return {key: normalize(value[key]) for key in sorted(value)}
        if isinstance(value, list):
            return [normalize(item) for item in value]
        return value

    unsigned = dict(manifest)
    unsigned.pop("signature", None)
    return json.dumps(normalize(unsigned), ensure_ascii=False, separators=(",", ":")).encode("utf-8")

def sign_ed25519(private_key_path: str, canonical: bytes) -> bytes:
    with tempfile.TemporaryDirectory() as directory:
        signature = Path(directory) / "signature"
        original = Path(directory) / "original"
        original.write_bytes(canonical)
        subprocess.run(
            ["openssl", "pkeyutl", "-sign", "-inkey", private_key_path, "-rawin", "-in", str(original), "-out", str(signature)],
            check=True,
        )
        return signature.read_bytes()

def verify_ed25519(public_key_der: bytes, canonical: bytes, signature: bytes) -> bool:
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        key = root / "public.der"
        original = root / "original"
        sig = root / "signature"
        key.write_bytes(public_key_der)
        original.write_bytes(canonical)
        sig.write_bytes(signature)
        result = subprocess.run(
            ["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", str(key), "-keyform", "DER", "-rawin", "-in", str(original), "-sigfile", str(sig)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return result.returncode == 0
```

Use this helper from both server and release tool.

- [ ] **Step 4: Implement routes, authentication, streaming, and atomic publication**

Implement `UpdateHandler.do_GET`, `do_PUT`, and `do_POST` with exact path dispatch. Add `_authorized()` by parsing `Authorization: Basic ...` and comparing both username/password with `constant_time_equals`. Read APK chunks of at most 1 MiB while enforcing `Content-Length <= MAX_UPLOAD_BYTES` and hashing with `hashlib.sha256()`. Publish manifest only after `verify_ed25519` and artifact checks pass. Return JSON errors exactly as the spec table defines.

- [ ] **Step 5: Run endpoint tests and verify pass**

Run: `python3 -m unittest -v server/http_update_server_test.py server/update_server_test.py`  
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add server/update_server.py server/update_server_test.py server/http_update_server_test.py server/openssl_manifest.py
git commit -m "feat(update): publish authenticated release artifacts"
```

---

### Task 12: Release Upload Tool

**Files:**
- Create: `tool/release_update.py`
- Test: `test/update/release_update_test.py`
- Modify: `.gitignore` if release metadata files need local exclusion.

**Interfaces:**
- Consumes: `canonical_json_bytes`, `sign_ed25519`.
- Produces CLI:
  ```bash
  python3 tool/release_update.py --notes "更新说明" [--dry-run] [--skip-build]
  ```
- Required environment variables: `AUTO_UPDATE_BASE_URL`, `AUTO_UPDATE_USERNAME`, `AUTO_UPDATE_PASSWORD`, `AUTO_UPDATE_SIGNING_KEY`.
- `AUTO_UPDATE_BASE_URL` must normalize to `https://jjji.online/updates/`.
- The tool uploads `PUT /updates/api/releases/{version}/apk`, then `POST /updates/api/releases/{version}/manifest`, then GETs `flowledger/current.json` and byte-compares the returned manifest with local JSON.

- [ ] **Step 1: Write failing release helper tests**

Create `test/update/release_update_test.py`:

```python
import tempfile
import unittest
from pathlib import Path

from tool.release_update import build_manifest, load_pubspec_version

class ReleaseUpdateTest(unittest.TestCase):
    def test_loads_pubspec_version(self):
        with tempfile.TemporaryDirectory() as root:
            pubspec = Path(root) / "pubspec.yaml"
            pubspec.write_text("name: flowledger\nversion: 1.2.3+45\n")
            version = load_pubspec_version(pubspec)
            self.assertEqual(version, {"versionName": "1.2.3", "versionCode": 45, "directory": "1.2.3+45"})

    def test_builds_signed_local_manifest_shape(self):
        manifest = build_manifest(
            version_name="1.0.1",
            version_code=2,
            sha256="a" * 64,
            size=10,
            notes="n",
            released_at="2026-12-07T00:00:00.000Z",
        )
        self.assertEqual(manifest["url"], "/updates/flowledger/files/1.0.1+2/app-release.apk")
        self.assertNotIn("signature", manifest)

if __name__ == "__main__":
    unittest.main()
```

- [ ] **Step 2: Run release tests and verify failure**

Run: `python3 -m unittest -v test/update/release_update_test.py`  
Expected: FAIL because the tool does not exist.

- [ ] **Step 3: Implement release tool**

Implement strict argument parsing and these functions:

```python
def load_pubspec_version(path: Path) -> dict:
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("version:"):
            raw = line.split(":", 1)[1].strip()
            version_name, version_code = raw.split("+")
            if not re.fullmatch(r"\d+\.\d+\.\d+", version_name) or not re.fullmatch(r"[1-9]\d*", version_code):
                raise ValueError(f"unsupported release version: {raw}")
            return {"versionName": version_name, "versionCode": int(version_code), "directory": raw}
    raise ValueError("pubspec.yaml has no version")

def build_manifest(*, version_name: str, version_code: int, sha256: str, size: int, notes: str, released_at: str) -> dict:
    directory = f"{version_name}+{version_code}"
    return {
        "schema": 1,
        "appId": "online.jjji.flowledger",
        "versionName": version_name,
        "versionCode": version_code,
        "releasedAt": released_at,
        "notes": notes,
        "url": f"/updates/flowledger/files/{directory}/app-release.apk",
        "sha256": sha256,
        "size": size,
    }
```

Use `subprocess.run(["flutter", "build", "apk", "--release", "--target-platform", "android-arm64"], check=True)`. Use `http.client.HTTPSConnection` with the request body as an open binary file to avoid loading the APK into memory. Add Basic Auth only to API requests. After manifest publish, GET and verify exact JSON equality.

- [ ] **Step 4: Run release tool tests and verify pass**

Run: `python3 -m unittest -v test/update/release_update_test.py`  
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add tool/release_update.py test/update/release_update_test.py
git commit -m "feat(update): add signed APK release uploader"
```

---

### Task 13: Deployment Configuration and Runbook

**Files:**
- Create: `server/deploy/flowledger-update.service`
- Create: `server/deploy/nginx-jjji-online.conf`
- Modify: `docs/compliance.md`
- Create: `docs/deploy/auto-update.md`

**Interfaces:**
- Produces server env keys exactly: `FLOWLEDGER_UPDATE_LISTEN`, `UPDATE_USERNAME`, `UPDATE_PASSWORD`, `UPDATE_PUBLIC_KEY`, `UPDATE_DATA_DIR`.
- Produces systemd unit executable `/usr/local/bin/flowledger-update-server`.
- Produces Nginx routes exactly as the spec.

- [ ] **Step 1: Add systemd and environment templates**

Create `server/deploy/flowledger-update.service`:

```ini
[Unit]
Description=FlowLedger Android update server
After=network.target

[Service]
Type=simple
User=flowledger-update
Group=flowledger-update
EnvironmentFile=/etc/flowledger-update/env
ExecStart=/usr/local/bin/flowledger-update-server
Restart=on-failure
RestartSec=2
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ReadWritePaths=/var/lib/flowledger-updates

[Install]
WantedBy=multi-user.target
```

Create `server/deploy/env.example` with variable names only, no secret values, and comments requiring `chmod 600`.

- [ ] **Step 2: Add Nginx configuration**

Create the exact three-location configuration from the spec: current-manifest proxy, API proxy with `client_max_body_size 300m` and `proxy_request_buffering off`, and APK static alias `/var/lib/flowledger-updates/files/`. Include HTTP-to-HTTPS redirect. Document that the existing `jjji.online` certificate paths should replace template paths.

- [ ] **Step 3: Write runbook**

In `docs/deploy/auto-update.md`, include exact commands for:

1. Creating `/var/lib/flowledger-updates` and system user.
2. Installing `server/update_server.py` to `/usr/local/bin/flowledger-update-server` with a `#!/usr/bin/env python3` shebang.
3. Creating environment file with key names and `chmod 600`.
4. Installing systemd/Nginx files and running `systemctl daemon-reload`, `systemctl enable --now flowledger-update`, `nginx -t`, `systemctl reload nginx`.
5. Exporting local release variables, including `read -rs AUTO_UPDATE_PASSWORD`.
6. Running `python3 tool/release_update.py --notes "..."`.
7. `curl -fsSI https://jjji.online/updates/flowledger/current.json`.
8. Verifying API 401 without credentials.
9. Rotating Basic Auth credentials by editing env and restarting service.
10. Explicitly warning that API password rotation does not rotate the Ed25519 key.

In `docs/compliance.md`, add the four privacy sentences required by spec section 11.

- [ ] **Step 4: Validate configuration text**

Run: `python3 -m py_compile server/update_server.py server/openssl_manifest.py tool/release_update.py && nginx -t`  
Expected: Python compile PASS. `nginx -t` may only be run where Nginx is installed; on the local workstation, record that deployment host must run it before reload.

- [ ] **Step 5: Commit**

```bash
git add server/deploy docs/deploy/auto-update.md docs/compliance.md
git commit -m "docs(update): add secure deployment runbook"
```

---

### Task 14: End-to-End and Regression Verification

**Files:**
- Modify only tests or small compatibility fixes discovered during verification.

**Interfaces:**
- Consumes all tasks above.
- Produces final release readiness evidence.

- [ ] **Step 1: Run static/test/build gate**

Run: `flutter analyze && flutter test && python3 -m unittest discover -s test -p '*update*_test.py' && flutter build apk --release --target-platform android-arm64`  
Expected: all PASS and `build/app/outputs/flutter-apk/app-release.apk` exists.

- [ ] **Step 2: Local server integration**

Run the Python server with a temporary data dir and the generated local public key. Use `tool/release_update.py --skip-build` against `http://127.0.0.1:8080/updates/` only if the tool explicitly permits a local HTTP test base URL; otherwise add an internal `--allow-insecure-local-base-url` flag accepted only when the host is `127.0.0.1` or `localhost`. Verify upload, publish, GET equality, API 401, hash mismatch rejection, and signature tampering rejection.

- [ ] **Step 3: Sign cross-platform vector**

Sign the canonical manifest from Task 2 with `/Users/tut/.config/flowledger-update/ed25519_private.pem` using OpenSSL. Verify it using `verifyUpdateManifest`. Record the successful verification in the task notes. Never commit the private key or generated signature fixture if it depends on mutable release content.

- [ ] **Step 4: Install to Honor debug device**

Run:

```bash
cp build/app/outputs/flutter-apk/app-release.apk /mnt/d/apps/pcsuite/adb/flow.apk
cd /mnt/d/apps/pcsuite/adb && ./adb.exe -s AXGE022504000238 install -r flow.apk
```

Use the existing `/Users/tut/Workspace/auto_billing/tool/install_android.sh` when available. Verify settings card, manual check, download, installer launch, and retained local data.

- [ ] **Step 5: Commit final fixes**

```bash
git add -A
git commit -m "test(update): verify signed release flow"
```

Only run this after reviewing `git diff --staged`; do not commit APKs, secrets, private keys, or generated release data.

---

## Self-Review Checklist

- Spec coverage: Tasks 1–8 implement manifest, signature, preferences, API, downloader, controller, installer, and UI. Task 9 implements boot/settings/privacy-gated startup behavior. Tasks 10–13 implement server, release tool, Nginx/systemd/runbook, and compliance text. Task 14 covers cross-platform signing, local integration, build, and device verification.
- Placeholder scan: No `TBD` or deferred implementation markers are allowed in executed work. Task 8 explicitly replaces the test-only final class with a real `UpdateManifestSource` interface; Task 9 explicitly replaces the temporary `_NoDevice` with the real `DeviceBridge` implementation before running.
- Type consistency: Controller consumes `UpdateManifestSource`, not the concrete `UpdateApi`, so UI fakes and HTTPS implementation share the same interface. Canonical/signature helpers use the same field set and compact sorted JSON in Dart and Python.
