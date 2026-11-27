import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'port_info.dart';

/// COM ports from SetupAPI's "Ports (COM & LPT)" class, falling back to the
/// HARDWARE\DEVICEMAP\SERIALCOMM registry list when SetupAPI finds nothing.
List<SerialPortInfo> listWindowsPorts() {
  final api = _Api();
  final viaSetup = <SerialPortInfo>[];
  try {
    viaSetup.addAll(_setupApiPorts(api));
  } catch (_) {}
  if (viaSetup.isNotEmpty) return viaSetup;
  try {
    return [
      for (final com in _serialCommNames(api))
        SerialPortInfo(path: com, kind: SerialPortKind.other, description: com),
    ];
  } catch (_) {
    return [];
  }
}

List<SerialPortInfo> _setupApiPorts(_Api api) {
  final out = <SerialPortInfo>[];
  // GUID_DEVCLASS_PORTS {4D36E978-E325-11CE-BFC1-08002BE10318}
  final guid = calloc<_Guid>();
  guid.ref
    ..data1 = 0x4D36E978
    ..data2 = 0xE325
    ..data3 = 0x11CE;
  const tail = [0xBF, 0xC1, 0x08, 0x00, 0x2B, 0xE1, 0x03, 0x18];
  for (var i = 0; i < 8; i++) {
    guid.ref.data4[i] = tail[i];
  }
  final set = api.getClassDevs(guid, nullptr, 0, 0x2 /* DIGCF_PRESENT */);
  calloc.free(guid);
  if (set == -1) return out;
  final info = calloc<_DevInfoData>();
  final buf = calloc<Uint16>(1024);
  final need = calloc<Uint32>();
  try {
    for (var i = 0;; i++) {
      info.ref.cbSize = sizeOf<_DevInfoData>();
      if (api.enumDeviceInfo(set, i, info) == 0) break;

      String prop(int which) {
        buf.value = 0;
        if (api.getDeviceRegistryProperty(set, info, which, nullptr, buf.cast(), 2048, need) == 0) return '';
        return buf.cast<Utf16>().toDartString();
      }

      buf.value = 0;
      final instanceId =
          api.getDeviceInstanceId(set, info, buf.cast(), 1024, need) != 0 ? buf.cast<Utf16>().toDartString() : '';
      final friendly = prop(0x0C /* SPDRP_FRIENDLYNAME */);
      final hardwareId = prop(0x01 /* SPDRP_HARDWAREID */);
      final mfg = prop(0x0B /* SPDRP_MFG */);
      final com = _portName(api, set, info);
      if (com == null || !com.toUpperCase().startsWith('COM')) continue; // LPT etc.

      final ids = '$hardwareId $instanceId';
      final isBt = ids.toUpperCase().contains('BTHENUM') || ids.toUpperCase().contains('BTHMODEM');
      if (isBt) {
        final addr = parseBtOutgoingAddress(instanceId);
        if (addr == null) continue; // incoming port: useless for talking to an adapter
        out.add(SerialPortInfo(
          path: com,
          kind: SerialPortKind.bluetooth,
          description: friendly.isEmpty ? com : friendly,
          btAddress: addr,
          btName: _btName(api, addr),
        ));
        continue;
      }
      final vp = parseVidPid(ids);
      final usb = vp.vid != null || ids.toUpperCase().contains('USB') || ids.toUpperCase().contains('FTDIBUS');
      out.add(SerialPortInfo(
        path: com,
        kind: usb ? SerialPortKind.usb : SerialPortKind.other,
        description: friendly.isEmpty ? com : friendly,
        vid: vp.vid,
        pid: vp.pid,
        serialNumber: parseFtdiSerial(instanceId),
        manufacturer: mfg.isEmpty ? null : mfg,
      ));
    }
  } finally {
    api.destroyDeviceInfoList(set);
    calloc.free(info);
    calloc.free(buf);
    calloc.free(need);
  }
  return out;
}

/// "COM5" from the device's PortName registry value.
String? _portName(_Api api, int set, Pointer<_DevInfoData> info) {
  final key = api.openDevRegKey(set, info, 1 /* DICS_FLAG_GLOBAL */, 0, 1 /* DIREG_DEV */, 0x20019 /* KEY_READ */);
  if (key == -1 || key == 0) return null;
  try {
    return _regString(api, key, 'PortName');
  } finally {
    api.regCloseKey(key);
  }
}

String? _regString(_Api api, int key, String value) {
  final name = value.toNativeUtf16();
  final data = calloc<Uint8>(512);
  final size = calloc<Uint32>()..value = 512;
  final type = calloc<Uint32>();
  try {
    if (api.regQueryValueEx(key, name, nullptr, type, data, size) != 0) return null;
    return data.cast<Utf16>().toDartString();
  } finally {
    malloc.free(name);
    calloc.free(data);
    calloc.free(size);
    calloc.free(type);
  }
}

/// The paired name Windows stores for a Bluetooth device ("OBDII",
/// "OBDLink MX+"), read from BTHPORT's device list.
String? _btName(_Api api, String address) {
  final sub = 'SYSTEM\\CurrentControlSet\\Services\\BTHPORT\\Parameters\\Devices\\'
          '${address.replaceAll(':', '').toLowerCase()}'
      .toNativeUtf16();
  final hkey = calloc<IntPtr>();
  try {
    if (api.regOpenKeyEx(_hklm, sub, 0, 0x20019 | 0x0100, hkey) != 0) return null;
    final key = hkey.value;
    try {
      final name = 'Name'.toNativeUtf16();
      final data = calloc<Uint8>(256);
      final size = calloc<Uint32>()..value = 256;
      final type = calloc<Uint32>();
      try {
        if (api.regQueryValueEx(key, name, nullptr, type, data, size) != 0) return null;
        final bytes = data.asTypedList(size.value).takeWhile((b) => b != 0).toList();
        final s = utf8.decode(bytes, allowMalformed: true).trim();
        return s.isEmpty ? null : s;
      } finally {
        malloc.free(name);
        calloc.free(data);
        calloc.free(size);
        calloc.free(type);
      }
    } finally {
      api.regCloseKey(key);
    }
  } finally {
    malloc.free(sub);
    calloc.free(hkey);
  }
}

/// Fallback: values under HKLM\HARDWARE\DEVICEMAP\SERIALCOMM ("COM3"…).
List<String> _serialCommNames(_Api api) {
  final out = <String>[];
  final sub = r'HARDWARE\DEVICEMAP\SERIALCOMM'.toNativeUtf16();
  final hkey = calloc<IntPtr>();
  try {
    if (api.regOpenKeyEx(_hklm, sub, 0, 0x20019, hkey) != 0) return out;
    final key = hkey.value;
    final name = calloc<Uint16>(256);
    final nameLen = calloc<Uint32>();
    final data = calloc<Uint8>(256);
    final dataLen = calloc<Uint32>();
    try {
      for (var i = 0;; i++) {
        nameLen.value = 256;
        dataLen.value = 256;
        if (api.regEnumValue(key, i, name.cast(), nameLen, nullptr, nullptr, data, dataLen) != 0) break;
        out.add(data.cast<Utf16>().toDartString());
      }
    } finally {
      api.regCloseKey(key);
      calloc.free(name);
      calloc.free(nameLen);
      calloc.free(data);
      calloc.free(dataLen);
    }
  } finally {
    malloc.free(sub);
    calloc.free(hkey);
  }
  return out;
}

final class _Guid extends Struct {
  @Uint32()
  external int data1;
  @Uint16()
  external int data2;
  @Uint16()
  external int data3;
  @Array(8)
  external Array<Uint8> data4;
}

/// SP_DEVINFO_DATA: cbSize, ClassGuid, DevInst, Reserved (ULONG_PTR).
final class _DevInfoData extends Struct {
  @Uint32()
  external int cbSize;
  external _Guid classGuid;
  @Uint32()
  external int devInst;
  @IntPtr()
  external int reserved;
}

class _Api {
  _Api()
      : _s = DynamicLibrary.open('setupapi.dll'),
        _a = DynamicLibrary.open('advapi32.dll');

  final DynamicLibrary _s, _a;

  late final getClassDevs = _s.lookupFunction<IntPtr Function(Pointer<_Guid>, Pointer<Utf16>, IntPtr, Uint32),
      int Function(Pointer<_Guid>, Pointer<Utf16>, int, int)>('SetupDiGetClassDevsW');
  late final enumDeviceInfo = _s.lookupFunction<Int32 Function(IntPtr, Uint32, Pointer<_DevInfoData>),
      int Function(int, int, Pointer<_DevInfoData>)>('SetupDiEnumDeviceInfo');
  late final getDeviceRegistryProperty = _s.lookupFunction<
      Int32 Function(IntPtr, Pointer<_DevInfoData>, Uint32, Pointer<Uint32>, Pointer<Uint8>, Uint32, Pointer<Uint32>),
      int Function(int, Pointer<_DevInfoData>, int, Pointer<Uint32>, Pointer<Uint8>, int,
          Pointer<Uint32>)>('SetupDiGetDeviceRegistryPropertyW');
  late final getDeviceInstanceId = _s.lookupFunction<
      Int32 Function(IntPtr, Pointer<_DevInfoData>, Pointer<Utf16>, Uint32, Pointer<Uint32>),
      int Function(int, Pointer<_DevInfoData>, Pointer<Utf16>, int, Pointer<Uint32>)>('SetupDiGetDeviceInstanceIdW');
  late final openDevRegKey = _s.lookupFunction<IntPtr Function(IntPtr, Pointer<_DevInfoData>, Uint32, Uint32, Uint32, Uint32),
      int Function(int, Pointer<_DevInfoData>, int, int, int, int)>('SetupDiOpenDevRegKey');
  late final destroyDeviceInfoList =
      _s.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetupDiDestroyDeviceInfoList');

  late final regOpenKeyEx = _a.lookupFunction<Int32 Function(IntPtr, Pointer<Utf16>, Uint32, Uint32, Pointer<IntPtr>),
      int Function(int, Pointer<Utf16>, int, int, Pointer<IntPtr>)>('RegOpenKeyExW');
  late final regQueryValueEx = _a.lookupFunction<
      Int32 Function(IntPtr, Pointer<Utf16>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>, Pointer<Uint32>),
      int Function(int, Pointer<Utf16>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>, Pointer<Uint32>)>('RegQueryValueExW');
  late final regEnumValue = _a.lookupFunction<
      Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>,
          Pointer<Uint32>),
      int Function(int, int, Pointer<Utf16>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint8>,
          Pointer<Uint32>)>('RegEnumValueW');
  late final regCloseKey = _a.lookupFunction<Int32 Function(IntPtr), int Function(int)>('RegCloseKey');
}

/// HKEY_LOCAL_MACHINE is `(HKEY)(ULONG_PTR)(LONG)0x80000002`: the 32-bit
/// value is sign-extended on 64-bit Windows (0xFFFFFFFF80000002).
const _hklm = -0x7FFFFFFE;
