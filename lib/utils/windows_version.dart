import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

class WindowsVersion {
  static final bool supportsModernContextMenu =
      Platform.isWindows && _supportsModernContextMenu();

  static bool _supportsModernContextMenu() {
    final version = calloc<OSVERSIONINFOEX>();
    try {
      version.ref.dwOSVersionInfoSize = sizeOf<OSVERSIONINFOEX>();
      final getVersion = DynamicLibrary.open('ntdll.dll')
          .lookupFunction<
            Int32 Function(Pointer<OSVERSIONINFOEX>),
            int Function(Pointer<OSVERSIONINFOEX>)
          >('RtlGetVersion');
      return getVersion(version) == 0 &&
          version.ref.dwBuildNumber >= 22000 &&
          version.ref.wProductType == VER_NT_WORKSTATION;
    } finally {
      calloc.free(version);
    }
  }
}
