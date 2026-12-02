import 'package:test/test.dart';
import 'package:vertree/platform/windows_menu_model.dart';

class FakeRegistry {
  final keys = <String, WindowsMenuAction?>{'AnotherApp': null};
  String? failWrite;
  String? failRemove;

  bool apply(Set<WindowsMenuAction> selected, {required bool collapsed}) =>
      WindowsMenuPlan(selected, collapsed: collapsed).apply(
        write: (entry) {
          if (entry.key == failWrite) return false;
          keys[entry.key] = entry.action;
          return true;
        },
        remove: (key) {
          if (key == failRemove) return false;
          keys.removeWhere(
            (candidate, _) =>
                candidate == key || candidate.startsWith('$key\\'),
          );
          return true;
        },
      );

  Iterable<WindowsMenuAction> get actions => keys.values.nonNulls;
}

void main() {
  group('Windows 11 menu registration errors', () {
    test('recognizes missing menu registration files', () {
      final error = Win11MenuRegistrationException.fromOutput(
        'VERTREE_SPARSE_PACKAGE_MISSING: Win11 context menu package files are missing.',
      );
      expect(error.failure, Win11MenuRegistrationFailure.missingPackage);
      expect(error.code, isNull);
    });

    test('reports the policy HRESULT even when wrapped by another error', () {
      const diagnostics =
          'Deployment failed with 0x80073cf9. Policy: 0x80073cff';
      final error = Win11MenuRegistrationException.fromOutput(diagnostics);
      expect(error.failure, Win11MenuRegistrationFailure.policy);
      expect(error.code, '0x80073CFF');
      expect(error.details, diagnostics);
    });

    test('keeps other Windows deployment error codes', () {
      final error = Win11MenuRegistrationException.fromOutput(
        'Deployment failed with HRESULT: 0x80073CF3.',
      );
      expect(error.failure, Win11MenuRegistrationFailure.other);
      expect(error.code, '0x80073CF3');
    });
  });

  group('initial menu setup', () {
    test('Windows 11 prefers the modern menu', () async {
      final calls = <String>[];
      expect(
        await applyInitialWindowsMenu(
          supportsModernMenu: true,
          config: {},
          enableModernMenu: () async {
            calls.add('modern');
            return true;
          },
          enableLegacyMenu: () {
            calls.add('legacy');
            return true;
          },
        ),
        isTrue,
      );
      expect(calls, ['modern']);
    });

    for (final legacySuccess in [true, false]) {
      test(
        'modern failure falls back with legacy result $legacySuccess',
        () async {
          final calls = <String>[];
          expect(
            await applyInitialWindowsMenu(
              supportsModernMenu: true,
              config: {},
              enableModernMenu: () async {
                calls.add('modern');
                return false;
              },
              enableLegacyMenu: () {
                calls.add('legacy');
                return legacySuccess;
              },
            ),
            legacySuccess,
          );
          expect(calls, ['modern', 'legacy']);
        },
      );
    }

    test('older Windows uses the legacy menu', () async {
      expect(
        await applyInitialWindowsMenu(
          supportsModernMenu: false,
          config: {},
          enableModernMenu: () async => fail('Unexpected modern menu setup'),
          enableLegacyMenu: () => true,
        ),
        isTrue,
      );
    });

    test('setup preserves explicitly saved menu choices', () async {
      for (final config in <Map<String, dynamic>>[
        {Windows11MenuPreferences.enabledKey: false},
        {
          Windows11MenuPreferences.selectionKey: ['backup'],
        },
        {WindowsMenuPlan.selectionKey: <String>[]},
      ]) {
        expect(
          await applyInitialWindowsMenu(
            supportsModernMenu: true,
            config: config,
            enableModernMenu: () async => fail('Unexpected modern menu setup'),
            enableLegacyMenu: () => fail('Unexpected legacy menu setup'),
          ),
          isTrue,
        );
      }
    });
  });

  test('collapsed layout removes obsolete quick backup entries', () {
    final registry = FakeRegistry();
    final oldKey =
        '${WindowsMenuPlan.rootKey}\\shell\\RegistryVerTreeExpressBackup';
    registry.keys[oldKey] = null;
    registry.apply(WindowsMenuAction.values.toSet(), collapsed: true);
    expect(registry.keys.containsKey(oldKey), isFalse);
  });
  test('menu order has one immediate backup action', () {
    expect(WindowsMenuAction.values.map((action) => action.name), [
      'preview',
      'viewTree',
      'backup',
      'monitor',
      'share',
      'conversion',
      'fileUsage',
      'fastDelete',
    ]);
    expect(WindowsMenuAction.backup.verb, 'express-backup');
  });
  test('modern menu defaults and explicit empty selection are distinct', () {
    expect(
      Windows11MenuPreferences.fromConfig({}).actions,
      unorderedEquals(WindowsMenuAction.values),
    );
    expect(
      Windows11MenuPreferences.fromConfig({
        Windows11MenuPreferences.selectionKey: <String>[],
      }).actions,
      isEmpty,
    );
    expect(
      Windows11MenuPreferences.fromConfig({
        Windows11MenuPreferences.selectionKey: ['backup'],
        'windowsLegacyMenuActions': ['preview', 'fastDelete'],
      }).actions,
      {WindowsMenuAction.backup},
    );
  });

  test(
    'switching layouts preserves a partial selection without duplicates',
    () {
      final registry = FakeRegistry();
      final selected = {WindowsMenuAction.preview, WindowsMenuAction.monitor};
      for (final collapsed in [false, true, true, false, false]) {
        expect(registry.apply(selected, collapsed: collapsed), isTrue);
        expect(registry.actions, unorderedEquals(selected));
        expect(registry.keys.containsKey(WindowsMenuPlan.rootKey), collapsed);
        expect(registry.keys.containsKey('AnotherApp'), isTrue);
      }
    },
  );

  test(
    'individual switches work inside a submenu and remove the last root',
    () {
      final registry = FakeRegistry();
      registry.apply(WindowsMenuAction.values.toSet(), collapsed: true);
      registry.apply({WindowsMenuAction.preview}, collapsed: true);
      expect(registry.actions, [WindowsMenuAction.preview]);
      registry.apply({}, collapsed: true);
      expect(registry.keys.keys, ['AnotherApp']);
    },
  );

  test('disabling cleans both layouts and historical keys', () {
    final registry = FakeRegistry();
    registry.apply(WindowsMenuAction.values.toSet(), collapsed: true);
    for (final action in WindowsMenuAction.values) {
      registry.keys[action.keyName] = action;
    }
    for (final key in WindowsMenuPlan.obsoleteKeys) {
      registry.keys[key] = null;
    }
    expect(registry.apply({}, collapsed: false), isTrue);
    expect(registry.keys.keys, ['AnotherApp']);
  });

  test('a failed replacement does not remove the working layout', () {
    final registry = FakeRegistry();
    final selected = {WindowsMenuAction.preview, WindowsMenuAction.backup};
    registry.apply(selected, collapsed: false);
    registry.failWrite =
        '${WindowsMenuPlan.rootKey}\\shell\\${WindowsMenuAction.backup.keyName}';
    expect(registry.apply(selected, collapsed: true), isFalse);
    for (final action in selected) {
      expect(registry.keys[action.keyName], action);
    }
    registry.failWrite = null;
    expect(registry.apply(selected, collapsed: true), isTrue);
    expect(registry.actions, unorderedEquals(selected));
  });

  test('cleanup failure is reported and can be retried', () {
    final registry = FakeRegistry();
    registry.apply({WindowsMenuAction.preview}, collapsed: false);
    registry.failRemove = WindowsMenuAction.preview.keyName;
    expect(registry.apply({}, collapsed: false), isFalse);
    registry.failRemove = null;
    expect(registry.apply({}, collapsed: false), isTrue);
    expect(registry.keys.keys, ['AnotherApp']);
  });
}
