import 'dart:ffi';
import 'dart:io';

/// Platforms whose C library backs the bounded POSIX file primitives
/// (directory flush, profile ownership, private directory claim and exclusive
/// publish). Linux is qualified; Android and iOS availability is not
/// installed-device or power-loss qualification.
bool get posixFilePrimitivesSupported =>
    Platform.isLinux || Platform.isAndroid || Platform.isIOS;

/// Linux and Android open their C library by name. iOS links libSystem into
/// every process, so its symbols resolve from the process itself.
DynamicLibrary openPosixLibc() {
  if (Platform.isIOS) return DynamicLibrary.process();
  return DynamicLibrary.open(Platform.isAndroid ? 'libc.so' : 'libc.so.6');
}

/// `O_RDWR | O_CREAT`: Darwin defines O_CREAT as 0x200, Linux and Android's
/// bionic as 0100 (octal).
int get posixOpenReadWriteCreate => Platform.isIOS ? 0x0202 : 66;

/// `O_RDONLY | O_DIRECTORY` on Darwin.
const darwinOpenDirectory = 0x100000;
