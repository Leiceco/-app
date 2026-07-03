import 'package:flutter/material.dart';

/// 轻量级全局状态通知 —— 用于跨页面通知数据变更（新增/修改/删除记录、账本变更等）。
///
/// 用法：
///   AppState.notify();            // 发送通知
///   AppState.addListener(fn);     // 订阅（记得在 dispose 中 removeListener）
///
/// 设计要点：
///   - 使用纯回调列表替代 ValueNotifier，避免 ChangeNotifier 的 Flutter 框架集成
///     在 addPostFrameCallback 内同步 notifyListeners 时触发 _dependents.isEmpty 断言。
///   - notify() 将所有监听器调用延迟到帧结束后执行，确保 widget 树状态一致。
class AppState {
  AppState._();

  static final _listeners = <VoidCallback>[];

  /// 通知所有监听器刷新数据。调用方无需关心时机 —— 内部自动延迟到帧结束后执行。
  static void notify() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 拷贝列表避免遍历期间被修改
      final listeners = List<VoidCallback>.from(_listeners);
      for (final listener in listeners) {
        listener();
      }
    });
  }

  static void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  static void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }
}

/// 安全 setState：将 setState 延迟到帧结束后执行，避免 InheritedWidget
/// 停用期间触发 _dependents.isEmpty 断言失败。
///
/// 用于异步回调（如 _load() / _loadData()）中需要更新 UI 的场景。
/// 直接响应用户交互的 setState 无需使用此扩展。
extension SafeSetState on State {
  void safeSetState(VoidCallback fn) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(fn);
      }
    });
  }
}
