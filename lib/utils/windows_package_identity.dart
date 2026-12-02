import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;
import 'package:vertree/platform/windows_menu_model.dart';
import 'package:win32/win32.dart';

class WindowsPackageIdentity {
  static bool isPackaged() {
    final length = calloc<Uint32>();
    try {
      return GetCurrentPackageFullName(length, nullptr) ==
          ERROR_INSUFFICIENT_BUFFER;
    } finally {
      calloc.free(length);
    }
  }

  static Future<bool> isPackagedOrRegistered(String installDirectory) async {
    if (isPackaged()) return true;
    try {
      final result = await _runRegistration(installDirectory, checkOnly: true);
      return result.exitCode == 0;
    } on Win11MenuRegistrationException {
      return false;
    }
  }

  static Future<void> register(String installDirectory) async {
    final result = await _runRegistration(installDirectory);
    if (result.exitCode == 0) return;

    final details = [result.stderr, result.stdout]
        .map(
          (output) =>
              utf8.decode(output as List<int>, allowMalformed: true).trim(),
        )
        .where((output) => output.isNotEmpty)
        .join('\n');
    throw Win11MenuRegistrationException.fromOutput(
      details.isEmpty
          ? 'PowerShell exited with code ${result.exitCode}.'
          : details,
    );
  }

  static Future<ProcessResult> _runRegistration(
    String installDirectory, {
    bool checkOnly = false,
  }) async {
    final scriptPath = path.join(
      installDirectory,
      'win11_packaging',
      'install_sparse_package.ps1',
    );
    if (!await File(scriptPath).exists()) {
      throw Win11MenuRegistrationException(
        Win11MenuRegistrationFailure.missingPackage,
        'Package registration script is missing at $scriptPath.',
      );
    }

    final systemRoot = Platform.environment['SystemRoot'];
    final powershell = systemRoot == null
        ? 'powershell.exe'
        : path.join(
            systemRoot,
            'System32',
            'WindowsPowerShell',
            'v1.0',
            'powershell.exe',
          );
    try {
      return await Process.run(
        powershell,
        [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          scriptPath,
          '-ExternalLocation',
          installDirectory,
          checkOnly ? '-CheckRegistration' : '-EnsureRegistration',
        ],
        stdoutEncoding: null,
        stderrEncoding: null,
      );
    } on ProcessException catch (error) {
      throw Win11MenuRegistrationException(
        Win11MenuRegistrationFailure.other,
        error.toString(),
      );
    }
  }
}
