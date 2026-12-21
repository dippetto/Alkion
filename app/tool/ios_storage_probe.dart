// iOS storage probe: a separate Flutter entry point for a fresh iOS simulator
// (ios-ci.yml), never part of the app. Build it with
// `flutter build ios --simulator --debug -t tool/ios_storage_probe.dart`.
//
// It runs the POSIX file primitives and opens a real profile and store in its
// own disposable app container, then writes ios-storage-probe.json into the
// container's Application Support directory for the runner to read. A
// simulator pass is not device or power-loss qualification.
import 'dart:convert';
import 'dart:io';

import 'package:alkion/export/exclusive_publish.dart';
import 'package:alkion/files/document_access.dart';
import 'package:alkion/files/private_directory.dart';
import 'package:alkion/identity/alkion_profile.dart';
import 'package:alkion/identity/directory_durability.dart';
import 'package:alkion/main.dart'
    show
        checkedAlkionSupportRoot,
        iosContainerSupportDirectory,
        openAlkionStore;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final checks = <String, String>{};
  Future<void> check(String name, Future<void> Function() body) async {
    try {
      await body();
      checks[name] = 'ok';
    } on Object catch (error) {
      checks[name] = '$error';
    }
  }

  final support = await iosContainerSupportDirectory(
    await getApplicationSupportDirectory(),
  );
  final scratch = p.join(
    support.path,
    'ios-storage-probe-${DateTime.now().microsecondsSinceEpoch}',
  );

  await check('private directory claim', () async {
    claimPrivateDirectory(scratch);
    final mode = FileStat.statSync(scratch).mode & 0x1ff;
    if (mode & 0x3f != 0) throw StateError('mode ${mode.toRadixString(8)}');
  });
  await check('existing directory refused', () async {
    try {
      claimPrivateDirectory(scratch);
    } on DocumentException {
      return;
    }
    throw StateError('an existing directory was claimed');
  });
  await check('directory flush', () async => flushDirectory(scratch));
  await check('profile ownership', () async {
    final lock = p.join(scratch, '.probe.lock');
    final first = ProfileOwnership.acquire(lock);
    try {
      try {
        ProfileOwnership.acquire(lock).close();
        throw StateError('a second owner acquired the lock');
      } on FileSystemException {
        // Refused while the first owner holds it.
      }
      final mode = FileStat.statSync(lock).mode & 0x1ff;
      if (mode != 0x180) throw StateError('mode ${mode.toRadixString(8)}');
    } finally {
      first.close();
    }
    ProfileOwnership.acquire(lock).close();
  });
  await check('exclusive publish', () async {
    final target = p.join(scratch, 'published');
    final first = await File(p.join(scratch, 'first')).writeAsBytes([1, 2]);
    final second = await File(p.join(scratch, 'second')).writeAsBytes([3]);
    if (!publishExclusive(first.path, target)) {
      throw StateError('the first publish collided');
    }
    if (publishExclusive(second.path, target)) {
      throw StateError('an existing name was replaced');
    }
    final bytes = await File(target).readAsBytes();
    if (bytes.length != 2 || bytes[0] != 1 || bytes[1] != 2) {
      throw StateError('published bytes changed: $bytes');
    }
  });

  String? profileId;
  await check('support root has no links', () async {
    final root = await checkedAlkionSupportRoot();
    await AlkionProfile.checkedRoot(supportRoot: root);
  });
  await check('profile and store', () async {
    final root = await checkedAlkionSupportRoot();
    final profile = await AlkionProfile.open(supportRoot: root);
    profileId = profile.profileId;
    final store = await openAlkionStore(profile);
    try {
      final version = await store.get('PRAGMA user_version');
      if ((version['user_version'] as int? ?? 0) <= 0) {
        throw StateError('schema not applied: $version');
      }
    } finally {
      await store.close();
    }
  });
  await check('profile reopens with the same identity', () async {
    final root = await checkedAlkionSupportRoot();
    final again = await AlkionProfile.existing(supportRoot: root);
    if (again == null || again.profileId != profileId) {
      throw StateError('profile changed: ${again?.profileId}');
    }
  });

  final ok = checks.values.every((value) => value == 'ok');
  final result = const JsonEncoder.withIndent(
    '  ',
  ).convert({'ok': ok, 'support': support.path, 'checks': checks});
  await File(
    p.join(support.path, 'ios-storage-probe.json'),
  ).writeAsString(result, flush: true);
  // ignore: avoid_print
  print('alkion-ios-storage-probe $result');
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text(ok ? 'iOS storage probe: PASS' : 'FAIL')),
    ),
  );
}
