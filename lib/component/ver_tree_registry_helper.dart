import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:vertree/component/app_launch_args.dart';
import 'package:vertree/component/elevated_task.dart';
import 'package:vertree/component/file_utils.dart';
import 'package:vertree/component/i18n_lang.dart';
import 'configer.dart';
import 'app_logger.dart';
import 'package:vertree/platform/windows_menu_model.dart';
import 'package:vertree/utils/windows_package_identity.dart';
import 'package:vertree/utils/windows_registry_util.dart';
import 'package:vertree/utils/windows_shell_notify.dart';
import 'package:vertree/utils/windows_version.dart';

class VerTreeRegistryService {
  VerTreeRegistryService({
    required this.configer,
    required this.appLocale,
    required this.logger,
  });
  final Configer configer;
  final AppLocale appLocale;
  final AppLogger logger;
  static const legacyMenuCollapsedConfigKey = 'legacyMenuCollapsed';
  static const appName = 'VerTree';
  static const runRegistryPath =
      r'Software\Microsoft\Windows\CurrentVersion\Run';
  static const win11HandlerName = 'Vertree';
  static const win11HandlerClsid = '{BFD9F3B4-3C8C-4B1C-8E57-1F4BA6A96F3E}';
  String get _autoStartCommand => buildWindowsLaunchCommand(
    Platform.resolvedExecutable,
    arguments: const [startupLaunchArg],
  );

  Set<WindowsMenuAction> _selection() {
    final saved = configer.toJson()[WindowsMenuPlan.selectionKey];
    if (saved is List) {
      return WindowsMenuAction.values
          .where((action) => saved.contains(action.name))
          .toSet();
    }
    // The current settings file is authoritative; do not reconstruct a
    // selection from old registry entries or silently enable preview.
    return <WindowsMenuAction>{};
  }

  bool get _collapsed =>
      configer.get<bool>(legacyMenuCollapsedConfigKey, false);

  bool isActionEnabled(WindowsMenuAction action) =>
      _selection().contains(action);

  bool setActionEnabled(WindowsMenuAction action, bool enabled) {
    final selected = _selection();
    if (enabled) {
      selected.add(action);
    } else {
      selected.remove(action);
    }
    return _apply(selected, collapsed: _collapsed);
  }

  bool applyLegacyMenus(bool enabled) =>
      applyLegacyMenusWithLayout(enabled, collapsed: _collapsed);

  bool applyLegacyMenusWithLayout(bool enabled, {required bool collapsed}) =>
      _apply(
        enabled ? WindowsMenuAction.values.toSet() : {},
        collapsed: collapsed,
      );

  bool setLegacyMenuLayout(bool collapsed) =>
      _apply(_selection(), collapsed: collapsed);

  void reAddContextMenu() {
    if (!_apply(
      _selection(),
      collapsed: _collapsed,
      cleanMachine: false,
      persistPreferences: false,
    )) {
      logger.error('同步右键菜单失败');
    }
  }

  String _title(WindowsMenuAction action) => switch (action) {
    WindowsMenuAction.fileUsage => switch (appLocale.lang) {
      Lang.zhCn || Lang.other => '解除占用',
      Lang.en => 'Inspect / release file usage',
      Lang.ja => 'ファイルの使用状況を確認',
    },
    WindowsMenuAction.fastDelete => switch (appLocale.lang) {
      Lang.zhCn || Lang.other => '删除',
      Lang.en => 'Fast delete (permanent)…',
      Lang.ja => '高速削除（完全削除）…',
    },
    WindowsMenuAction.conversion => switch (appLocale.lang) {
      Lang.zhCn || Lang.other => '转换格式',
      Lang.en => 'Convert format',
      Lang.ja => '形式を変換',
    },
    WindowsMenuAction.preview => appLocale.getText(
      LocaleKey.registryPreviewKeyName,
    ),
    WindowsMenuAction.backup => appLocale.getText(
      LocaleKey.registryBackupKeyName,
    ),
    WindowsMenuAction.monitor => appLocale.getText(
      LocaleKey.registryMonitorKeyName,
    ),
    WindowsMenuAction.share => appLocale.getText(
      LocaleKey.registryShareKeyName,
    ),
    WindowsMenuAction.viewTree => appLocale.getText(
      LocaleKey.registryViewTreeKeyName,
    ),
  };

  bool _apply(
    Set<WindowsMenuAction> selected, {
    required bool collapsed,
    bool cleanMachine = true,
    bool persistPreferences = true,
  }) {
    final dll = path.join(FileUtils.appDirPath(), 'vertree_context_menu.dll');
    for (final action in selected.where((action) => action.isFileTool)) {
      if (!File(dll).existsSync() ||
          !RegistryHelper.registerExplorerCommand(
            action.explorerCommandClsid!,
            dll,
          )) {
        return false;
      }
    }
    final plan = WindowsMenuPlan(selected, collapsed: collapsed);
    final root = RegistryHelper.currentUserClassesShellPath;
    final success = plan.apply(
      write: (entry) {
        final parts = entry.key.split('\\');
        final keyName = parts.removeLast();
        final action = entry.action;
        return RegistryHelper.addContextMenuOptionAtPath(
          [root, ...parts].join('\\'),
          keyName,
          action == null ? 'Vertree' : _title(action),
          explorerCommandClsid: action?.explorerCommandClsid,
          command: action == null || action.isFileTool
              ? null
              : '"${Platform.resolvedExecutable}" ${action.verb} "%1"',
          iconPath: path.joinAll([
            FileUtils.appDirPath(),
            'data',
            'flutter_assets',
            'assets',
            'img',
            ...(action?.icon ?? 'logo/logo.ico').split('/'),
          ]),
          isSubmenu: entry.isSubmenu,
        );
      },
      remove: (key) {
        final parts = key.split('\\');
        final keyName = parts.removeLast();
        return RegistryHelper.removeContextMenuOptionByKeyAtPath(
          [root, ...parts].join('\\'),
          keyName,
        );
      },
    );
    if (!success) return false;
    const folderRoot = r'Software\Classes\Directory\shell';
    for (final action in WindowsMenuAction.values.where(
      (action) => action.isFileTool,
    )) {
      final installed = selected.contains(action)
          ? RegistryHelper.addContextMenuOptionAtPath(
              folderRoot,
              action.keyName,
              _title(action),
              explorerCommandClsid: action.explorerCommandClsid,
              iconPath: dll,
            )
          : RegistryHelper.removeContextMenuOptionByKeyAtPath(
              folderRoot,
              action.keyName,
            );
      if (!installed) return false;
      if (!selected.contains(action)) {
        RegistryHelper.removeContextMenuOptionByKeyAtPath(
          r'Software\Classes\CLSID',
          action.explorerCommandClsid!,
        );
      }
    }
    if (cleanMachine && !_cleanMachineMenus()) return false;
    if (persistPreferences) {
      configer.set(
        WindowsMenuPlan.selectionKey,
        selected.map((action) => action.name).toList(),
      );
      configer.set(legacyMenuCollapsedConfigKey, collapsed);
    }
    WindowsShellNotify.associationsChanged();
    return true;
  }

  bool _cleanMachineMenus() {
    final keys = WindowsMenuPlan.topLevelKeys
        .where(RegistryHelper.checkMachineRegistryMenuExistsByKey)
        .toList();
    if (keys.isEmpty) return true;
    return ElevatedTaskRunner.runTaskSync(
      ElevatedTaskRunner.opRemoveLegacyMenus,
      payload: {'keys': keys, 'hive': 'machine'},
    );
  }

  Future<bool> applyInitialSetup({
    required void Function(Win11MenuRegistrationException) onLegacyMenuFallback,
  }) async {
    Win11MenuRegistrationException? modernFailure;
    final menus = await applyInitialWindowsMenu(
      supportsModernMenu: WindowsVersion.supportsModernContextMenu,
      config: configer.toJson(),
      enableModernMenu: () async {
        try {
          await addWin11ContextMenuHandler();
          return true;
        } on Win11MenuRegistrationException catch (error) {
          logger.error('Cannot set up modern Windows menu: $error');
          modernFailure = error;
          return false;
        }
      },
      enableLegacyMenu: () => applyLegacyMenus(true),
    );
    final failure = modernFailure;
    if (menus && failure != null) onLegacyMenuFallback(failure);
    final autoStart = enableAutoStart();
    return menus && autoStart;
  }

  Future<void> addWin11ContextMenuHandler() async {
    if (!WindowsVersion.supportsModernContextMenu) {
      throw const Win11MenuRegistrationException(
        Win11MenuRegistrationFailure.other,
        'The modern context menu requires Windows 11.',
      );
    }
    if (!WindowsPackageIdentity.isPackaged()) {
      await WindowsPackageIdentity.register(FileUtils.appDirPath());
    }

    if (RegistryHelper.checkWin11ContextMenuHandler(
      win11HandlerName,
      win11HandlerClsid,
    )) {
      final cleaned = RegistryHelper.removeWin11ContextMenuHandler(
        win11HandlerName,
        win11HandlerClsid,
      );
      _retryWithElevation(
        actionName: '清理旧 Win11 菜单注册',
        success: cleaned,
        allowElevation: true,
        operation: ElevatedTaskRunner.opRemoveWin11Menu,
        payload: {'handlerName': win11HandlerName, 'clsid': win11HandlerClsid},
      );
    }
    configer.set(Windows11MenuPreferences.enabledKey, true);
    WindowsShellNotify.associationsChanged();
  }

  bool removeWin11ContextMenuHandler() {
    // Package identity is managed by the installer; the shell extension reads this flag.
    configer.set(Windows11MenuPreferences.enabledKey, false);
    WindowsShellNotify.associationsChanged();
    return true;
  }

  void notifyMenuPreferencesChanged() =>
      WindowsShellNotify.associationsChanged();

  Future<bool> checkWin11ContextMenuHandler() async =>
      WindowsVersion.supportsModernContextMenu &&
      await WindowsPackageIdentity.isPackagedOrRegistered(
        FileUtils.appDirPath(),
      );

  bool _retryWithElevation({
    required String actionName,
    required bool success,
    required bool allowElevation,
    required String operation,
    Map<String, dynamic>? payload,
  }) {
    if (success || !allowElevation) {
      return success;
    }

    logger.info('$actionName 普通权限失败，尝试请求管理员权限...');
    final elevatedSuccess = ElevatedTaskRunner.runTaskSync(
      operation,
      payload: payload,
    );
    if (elevatedSuccess) {
      logger.info('$actionName 提权执行成功');
    } else {
      logger.error(
        '$actionName 提权执行失败: ${ElevatedTaskRunner.lastError ?? "unknown error"}',
      );
    }
    return elevatedSuccess;
  }

  bool enableAutoStart({bool allowElevation = true}) {
    bool success = RegistryHelper.enableAutoStart(
      runRegistryPath,
      appName,
      _autoStartCommand,
    );
    success = _retryWithElevation(
      actionName: '启用开机自启',
      success: success,
      allowElevation: allowElevation,
      operation: ElevatedTaskRunner.opEnableAutoStart,
      payload: {
        'runRegistryPath': runRegistryPath,
        'appName': appName,
        'appCommand': _autoStartCommand,
      },
    );
    return success;
  }

  bool disableAutoStart({bool allowElevation = true}) {
    if (!isAutoStartEnabled()) {
      return true;
    }
    bool success = RegistryHelper.disableAutoStart(runRegistryPath, appName);
    success = _retryWithElevation(
      actionName: '禁用开机自启',
      success: success,
      allowElevation: allowElevation,
      operation: ElevatedTaskRunner.opDisableAutoStart,
      payload: {'runRegistryPath': runRegistryPath, 'appName': appName},
    );
    return success;
  }

  bool isAutoStartEnabled() {
    return RegistryHelper.isAutoStartEnabled(runRegistryPath, appName);
  }
}
