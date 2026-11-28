import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Parses the Available column of `df -Pk` output, in KiB.
int? parseDfAvailableKb(String output) {
  final lines = output.split('\n').where((l) => l.trim().isNotEmpty).toList();
  if (lines.length < 2) return null;
  final cols = lines[1].trim().split(RegExp(r'\s+'));
  if (cols.length < 4) return null;
  return int.tryParse(cols[3]);
}

/// Free bytes on the volume holding [path] (Windows, Linux, macOS); null when
/// unknown. Never throws.
Future<int?> desktopFreeBytes(String path) async {
  try {
    final dir = _existingParent(path);
    if (Platform.isWindows) return _windowsFree(dir);
    final r = await Process.run('df', [
      '-Pk',
      dir,
    ]).timeout(const Duration(seconds: 5));
    if (r.exitCode != 0) return null;
    final kb = parseDfAvailableKb(r.stdout as String);
    return kb == null ? null : kb * 1024;
  } catch (_) {
    return null;
  }
}

/// Raw OS version string from dart:io.
String osVersionString() => Platform.operatingSystemVersion;

/// OS name, short version and arch, e.g. 'Linux 6.8 (x86_64)'.
String desktopDetail(String osName) {
  try {
    final v = RegExp(r'\d+(\.\d+)?')
        .firstMatch(Platform.operatingSystemVersion)
        ?.group(0);
    final arch = switch (Abi.current()) {
      Abi.linuxX64 || Abi.macosX64 || Abi.windowsX64 => 'x86_64',
      Abi.linuxArm64 || Abi.macosArm64 || Abi.windowsArm64 => 'arm64',
      Abi.linuxIA32 || Abi.windowsIA32 => 'x86',
      Abi.linuxArm => 'arm',
      _ => Abi.current().toString(),
    };
    return '$osName${v == null ? '' : ' $v'} ($arch)';
  } catch (_) {
    return Platform.operatingSystem;
  }
}

String _existingParent(String path) {
  var p = path;
  while (!Directory(p).existsSync()) {
    final up = Directory(p).parent.path;
    if (up == p) break;
    p = up;
  }
  return p;
}

int? _windowsFree(String dir) {
  final lib = DynamicLibrary.open('kernel32.dll');
  final fn = lib
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        ),
        int Function(
          Pointer<Utf16>,
          Pointer<Uint64>,
          Pointer<Uint64>,
          Pointer<Uint64>,
        )
      >('GetDiskFreeSpaceExW');
  final p = dir.toNativeUtf16();
  final avail = calloc<Uint64>();
  try {
    return fn(p, avail, nullptr, nullptr) != 0 ? avail.value : null;
  } finally {
    calloc.free(p);
    calloc.free(avail);
  }
}
