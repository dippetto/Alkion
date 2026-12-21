import 'dart:io';

import 'package:alkion/main.dart' show iosContainerSupportDirectory;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('iOS container support directory', () {
    late Directory temporary;
    late Directory real;
    late Link linked;
    setUp(() async {
      temporary = await Directory.systemTemp.createTemp('alkion-ios-support-');
      // Stands in for /var -> /private/var above the app container.
      real = await Directory(
        p.join(temporary.path, 'private', 'Application Support'),
      ).create(recursive: true);
      linked = await Link(
        p.join(temporary.path, 'var'),
      ).create(p.join(temporary.path, 'private'));
    });
    tearDown(() => temporary.delete(recursive: true));

    test('iOS starts from the real path of the supplied directory', () async {
      final supplied = Directory(p.join(linked.path, 'Application Support'));
      final support = await iosContainerSupportDirectory(supplied, isIOS: true);
      expect(support.path, await real.resolveSymbolicLinks());
      expect(
        await FileSystemEntity.type(
          p.dirname(support.path),
          followLinks: false,
        ),
        FileSystemEntityType.directory,
      );
    });

    test('other platforms keep the supplied directory unresolved', () async {
      final supplied = Directory(p.join(linked.path, 'Application Support'));
      final support = await iosContainerSupportDirectory(
        supplied,
        isIOS: false,
      );
      expect(support.path, supplied.path);
    });

    test('a missing iOS directory fails instead of being created', () async {
      final missing = Directory(p.join(linked.path, 'missing'));
      await expectLater(
        iosContainerSupportDirectory(missing, isIOS: true),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        await FileSystemEntity.type(
          p.join(real.parent.path, 'missing'),
          followLinks: false,
        ),
        FileSystemEntityType.notFound,
      );
    });
  });
}
