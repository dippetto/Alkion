import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import '../util/posix_libc.dart';

/// Bounded Linux/Android/iOS libc directory fsync. Linux is qualified in this
/// phase; availability on Android and iOS is not installed-device or
/// power-loss qualification.
void flushDirectory(String path) {
  if (!posixFilePrimitivesSupported) {
    throw UnsupportedError(
      'Directory durability is unsupported on this platform',
    );
  }
  if (Platform.isIOS) {
    _flushDarwinDirectory(path);
    return;
  }
  final libc = openPosixLibc();
  final malloc = libc
      .lookupFunction<
        Pointer<Void> Function(IntPtr),
        Pointer<Void> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  final opendir = libc
      .lookupFunction<
        Pointer<Void> Function(Pointer<Uint8>),
        Pointer<Void> Function(Pointer<Uint8>)
      >('opendir');
  final dirfd = libc
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('dirfd');
  final fsync = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'fsync',
  );
  final closedir = libc
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('closedir');
  final bytes = utf8.encode(path);
  final pointer = malloc(bytes.length + 1).cast<Uint8>();
  if (pointer.address == 0) {
    throw const FileSystemException('Directory allocation failed');
  }
  Pointer<Void> directory = nullptr;
  try {
    pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
    // libc chooses its ABI's directory-only, noncreating open flags.
    directory = opendir(pointer);
    final descriptor = directory.address == 0 ? -1 : dirfd(directory);
    if (descriptor < 0 || fsync(descriptor) != 0) {
      throw FileSystemException(
        'Directory fsync failed; state preserved',
        path,
      );
    }
  } finally {
    if (directory.address != 0) {
      closedir(directory);
    }
    free(pointer.cast<Void>());
  }
}

/// Some Darwin SDKs define dirfd only as a macro, so iOS opens the directory
/// itself with O_RDONLY | O_DIRECTORY instead of opendir/dirfd. Darwin fsync
/// does not force the drive cache (that is F_FULLFSYNC); iOS durability is
/// not power-loss qualified.
void _flushDarwinDirectory(String path) {
  final libc = openPosixLibc();
  final malloc = libc
      .lookupFunction<
        Pointer<Void> Function(IntPtr),
        Pointer<Void> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('free');
  // open(2) is variadic; no mode is passed when nothing is created.
  final open = libc
      .lookupFunction<
        Int32 Function(Pointer<Uint8>, Int32),
        int Function(Pointer<Uint8>, int)
      >('open');
  final fsync = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'fsync',
  );
  final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
  );
  final bytes = utf8.encode(path);
  final pointer = malloc(bytes.length + 1).cast<Uint8>();
  if (pointer.address == 0) {
    throw const FileSystemException('Directory allocation failed');
  }
  var descriptor = -1;
  try {
    pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
    descriptor = open(pointer, darwinOpenDirectory);
    if (descriptor < 0 || fsync(descriptor) != 0) {
      throw FileSystemException(
        'Directory fsync failed; state preserved',
        path,
      );
    }
  } finally {
    if (descriptor >= 0) {
      close(descriptor);
    }
    free(pointer.cast<Void>());
  }
}

/// flock uses an open-file description, unlike process-scoped POSIX record
/// locks. Independent handles in another isolate of this process are refused.
final class ProfileOwnership {
  ProfileOwnership._(this._descriptor, this._close);
  final int _descriptor;
  final int Function(int) _close;
  bool _closed = false;
  static ProfileOwnership acquire(String path) {
    if (!posixFilePrimitivesSupported) {
      throw UnsupportedError('Profile ownership is unsupported');
    }
    final libc = openPosixLibc();
    final malloc = libc
        .lookupFunction<
          Pointer<Void> Function(IntPtr),
          Pointer<Void> Function(int)
        >('malloc');
    final free = libc
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('free');
    // open(2) is variadic. Apple arm64 passes variadic arguments on the
    // stack, so iOS declares the mode as one; Linux and Android keep their
    // existing fixed-argument call.
    final open = Platform.isIOS
        ? libc
              .lookupFunction<
                Int32 Function(Pointer<Uint8>, Int32, VarArgs<(Int32,)>),
                int Function(Pointer<Uint8>, int, int)
              >('open')
        : libc
              .lookupFunction<
                Int32 Function(Pointer<Uint8>, Int32, Int32),
                int Function(Pointer<Uint8>, int, int)
              >('open');
    final flock = libc
        .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
          'flock',
        );
    final close = libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
      'close',
    );
    final bytes = utf8.encode(path);
    final pointer = malloc(bytes.length + 1).cast<Uint8>();
    if (pointer.address == 0) {
      throw const FileSystemException('Ownership allocation failed');
    }
    var descriptor = -1;
    try {
      pointer.asTypedList(bytes.length + 1).setAll(0, [...bytes, 0]);
      descriptor = open(
        pointer,
        posixOpenReadWriteCreate,
        384,
      ); // O_RDWR|O_CREAT; owner-only mode 0600.
      if (descriptor < 0 || flock(descriptor, 6) != 0) {
        // LOCK_EX|LOCK_NB.
        if (descriptor >= 0) {
          close(descriptor);
        }
        throw FileSystemException(
          'Profile is already owned or unavailable',
          path,
        );
      }
      return ProfileOwnership._(descriptor, close);
    } finally {
      free(pointer.cast<Void>());
    }
  }

  void close() {
    if (!_closed) {
      _closed = true;
      _close(_descriptor);
    }
  }
}
