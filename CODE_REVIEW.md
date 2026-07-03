# 记账助手 (ocr_app) 代码审查报告

> **审查日期**：2026-06-27  
> **审查范围**：`D:\ocr_app\lib\` 全量代码（19 个 Dart 文件）  
> **Flutter SDK**：^3.11.5  
> **数据库**：SQLite (sqflite + FFI)

---

## 一、总体评分

| 维度 | 评分 | 说明 |
|------|------|------|
| 架构与分层 | **B** | 分层清晰但 Model 层未被使用；缺少 Repository 抽象 |
| 数据库设计 | **B+** | 表结构合理、索引到位；但分类与账本未关联 |
| 页面实现 | **B** | 功能完整，日期格式一致性存在隐患 |
| 错误处理 | **B** | 大部分关键操作有 try-catch，部分数据加载缺失 |
| 空状态处理 | **B+** | 主要页面有空状态提示，个别场景不足 |
| 代码质量 | **B+** | 命名规范、复用合理；存在未使用依赖 |

**综合评级：B**

---

## 二、阻塞问题（会导致崩溃或功能不可用）

### 🔴 B1. 日期格式不一致 —— 可能导致数据查询返回空结果

**位置**：`add_transaction_page.dart` 第 365 行 vs `statistics_page.dart` 第 59 行

**问题**：`_save()` 中用 `_date.toIso8601String()` 保存日期，返回的是完整 ISO 8601 时间戳：

```
2026-06-27T12:30:00.000   ← 实际存入数据库的 date 值
```

但统计查询 `_loadStats()` 中使用：

```dart
start = DateTime(_currentMonth.year, _currentMonth.month, 1).toIso8601String();
// 结果: "2026-06-01T00:00:00.000"
```

SQLite 中 TEXT 类型比较是按字典序的。如果 `_date` 的小时/分钟/秒导致 `date` 值大于 `end` 值，该记录会被排除；更致命的是，如果用户手动修改了系统时间后再记账，`date` 字段会包含不一致的时间部分，而 `strftime` 函数在 SQLite 中能解析 ISO 8601 格式，字典序比较也能工作一致（因为所有日期都用 `DateTime.now()` 的时间部分），所以**当前实际运行中可能不会出错**，但这是一个设计隐患，违反了 date 字段语义为 "日期" 的约定。

**影响**：`strftime('%d', date)` 在 SQLite 中能处理 ISO 8601 格式，但如果未来有人直接用 `yyyy-MM-dd` 格式插入数据会不一致。

**建议**：统一 `date` 字段格式为 `yyyy-MM-dd`（仅日期部分），修改 `_save()` 为：
```dart
'date': DateFormat('yyyy-MM-dd').format(_date),
```
同步修改所有 date 比较处使用相同格式。

### 🔴 B2. home_page.dart 日期比较跨月边界错误（1月→13月）

**位置**：`home_page.dart` 第 71 行

**问题**：
```dart
final nextMonth = DateTime(now.year, now.month + 1, 1).toIso8601String();
```

当 `now.month == 12` 时，`now.month + 1 == 13` 会抛出 `DateTime` 构造函数异常（Dart 中 month 范围为 1-12，超出会抛出 `ArgumentError`）。同样的问题存在于 `add_transaction_page.dart` 的 `_save()` 和 `anomaly_detector.dart` 第 55 行。

**修复**：改用 `DateTime(now.year, now.month, 0)` 取上月月末，或用：
```dart
final nextMonth = DateTime(now.year, now.month + 1, 0, 23, 59, 59).toIso8601String();
// Dart: day=0 表示上个月最后一天
```
或者统一使用 `DateFormat('yyyy-MM-dd')` + 字符串比较会更安全。

---

## 三、严重问题（功能缺陷）

### 🟡 S1. Model 类未被页面使用（死代码）

**位置**：`lib/models/*.dart`（4 个文件）

**问题**：`AccountBook`、`Budget`、`Category`、`Transaction` 四个 Model 类定义了完整的 `fromMap`/`toMap`/`copyWith` 方法，但所有页面中均使用 `Map<String, dynamic>` 直接操作数据。例如：

- `home_page.dart`：`List<Map<String, dynamic>> _transactions`
- `add_transaction_page.dart`：`List<Map<String, dynamic>> _expenseCategories`
- `budget_page.dart`：`List<Map<String, dynamic>> _budgets`

**影响**：类型安全缺失、字段名拼写错误无编译期检查、Model 中的 `copyWith` 等方法完全浪费。

**建议**：全面重构页面层使用 Model 类，或将 Model 文件删除以减少维护负担。

### 🟡 S2. 分类未按账本隔离

**位置**：`database_helper.dart` 表设计 + 全量页面

**问题**：`categories` 表没有 `book_id` 字段，所有账本共享同一套分类体系。如果用户在"家庭账本"和"公司账本"中需要不同的支出分类，无法实现。

**建议**：为 `categories` 表增加 `book_id` 字段（可为 NULL 表示全局分类）。

### 🟡 S3. add_transaction_page 中 _processing 状态可能不重置

**位置**：`add_transaction_page.dart` 第 93-114 行

**问题**：
```dart
Future<void> _ocrBill() async {
  if (_imageFile == null) return;
  setState(() => _processing = true);       // ← 设置为 true
  try {
    final result = await _ocr.extractBillInfo(_imageFile!);
    // ... 
  } on OCRException catch (e) { ... }
  catch (e) { ... }
  if (mounted) setState(() => _processing = false); // ← 只在 try-catch 后设置
}
```

如果 `_imageFile` 在 `setState` 之后、`extractBillInfo` 之前被外部修改为 null 或文件被删除，`extractBillInfo` 可能抛出非 `OCRException` 异常，但已经不在 try 块内（实际上在 try 块内——仔细看代码结构，`extractBillInfo` 在 try 块内）。真正的隐患是：如果 `setState(() => _processing = true)` 之后但在 `try` 块之前发生异步间隙被 dispose，`_processing` 永远不会重置。

更准确的隐患场景：Widget 在 `_ocrBill()` 执行期间被 dispose，`if (mounted) setState(...)` 的 guarded 行不会执行，`_processing` 保持 true。但因为是 dispose 了也看不到。所以实际影响有限。

**建议**：将 `_processing = false` 放入 `finally` 块：
```dart
try {
  // ...
} catch (e) {
  // ...
} finally {
  if (mounted) setState(() => _processing = false);
}
```

### 🟡 S4. home_page.dart 缺少 try-catch 保护

**位置**：`home_page.dart` `_loadData()` 方法（第 68-130 行）

**问题**：`_loadData()` 中有 6 次数据库查询，没有任何 try-catch。如果数据库文件损坏、磁盘满或 SQL 执行失败，整个页面会抛未捕获异常。虽然有全局 ErrorWidget 兜底，但用户体验差。

**建议**：为 `_loadData()` 添加 try-catch 并在 catch 中展示错误状态。

### 🟡 S5. settings_page.dart 允许删除最后一个账本

**位置**：`settings_page.dart` `_deleteBook()` 方法

**问题**：删除最后一个账本后，首页、统计页等依赖 `_currentBookId` 的地方会出现空引用或显示异常。虽然 `home_page.dart` 有 `orElse` 兜底，但用户体验不佳。

**建议**：当 `_books.length == 1` 时禁止删除，或弹出提示"至少保留一个账本"。

### 🟡 S6. 暗色主题未配置

**位置**：`main.dart` 第 27-34 行

**问题**：`ThemeData` 仅配置了 `Brightness.light`，没有 `darkTheme`。在系统设置暗色模式时，应用会使用 Material 3 的默认暗色主题，但自定义的 `colorScheme` 和 `appBarTheme` 不生效。

**建议**：添加 `darkTheme` 配置：
```dart
darkTheme: ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF4CAF50),
    brightness: Brightness.dark,
  ),
  useMaterial3: true,
),
```

---

## 四、改进建议（设计优化）

### 💡 I1. 引入 Repository 层

当前所有页面直接调用 `DatabaseHelper.database` + 手写 SQL，SQL 分散在 5 个页面和 5 个 Service 中。建议创建 Repository 类统一管理数据访问：

```dart
class TransactionRepository {
  final Database _db;
  Future<List<Transaction>> getByBookId(int bookId, {String? type, DateTime? start, DateTime? end});
  Future<void> insert(Transaction t);
  Future<void> delete(int id);
}
```

### 💡 I2. 使用 Riverpod/Provider 做状态管理

当前使用 `AppState`（ValueNotifier）做全局刷新，所有页面收到通知后全量重载数据。对于复杂页面（如 statistics_page 切换月份），这样效率低。建议引入轻量状态管理（如 `provider` 或 `riverpod`）。

### 💡 I3. 预算页支持分类预算

`budget_page.dart` 的 `_addBudget()` 中 `category_id` 硬编码为 `null`，仅支持总预算。而数据库 `budgets` 表已设计了 `category_id` 字段，UI 层面未利用。

**建议**：增加分类选择器，允许用户对特定分类设置预算。

### 💡 I4. 设置页支持分类编辑和删除

当前分类只能查看和添加，不支持重命名、删除、排序调整。

### 💡 I5. 清理未使用依赖

`pubspec.yaml` 中 `csv: ^6.0.0` 未被任何代码引用，应移除以减少包体积。

### 💡 I6. 增加 `analysis_options.yaml` 的 Lint 规则

当前仅使用默认 `flutter_lints`，建议启用更严格的规则：
```yaml
linter:
  rules:
    - require_trailing_commas
    - prefer_const_constructors
    - unawaited_futures
    - use_key_in_widget_constructors
```

### 💡 I7. OCR Service 增加缓存命中提示

`OCRService._getRecognizer` 使用 lazy init，但 OCR 识别本身没有结果缓存。如果用户对同一张图片多次识别（如重试），建议缓存识别结果。

### 💡 I8. strftime 跨平台注意事项

SQLite 的 `strftime` 在 Windows 桌面端（通过 `sqlite3_flutter_libs`）和移动端行为一致，因为 `sqlite3_flutter_libs` 在所有平台提供相同的 SQLite 版本。当前代码中使用 `strftime('%m', date)` 和 `strftime('%d', date)` 不会有跨平台兼容性问题——但前提是 `date` 格式一致。建议统一为 `yyyy-MM-dd`。

---

## 五、各文件评分

| 文件 | 评分 | 问题摘要 |
|------|:----:|----------|
| `main.dart` | **B+** | 缺暗色主题、缺 NotificationService.init 错误处理 |
| `database/database_helper.dart` | **B+** | 表结构合理、索引到位；分类-账本未关联；onUpgrade 清空数据 |
| `models/account_book.dart` | **C** | 定义完整但未被页面使用 |
| `models/budget.dart` | **C** | 定义完整但未被页面使用 |
| `models/category.dart` | **C** | 定义完整但未被页面使用 |
| `models/transaction.dart` | **C** | 定义完整但未被页面使用 |
| `pages/home_page.dart` | **B+** | 跨月边界 bug；缺 try-catch；空状态处理良好 |
| `pages/add_transaction_page.dart` | **B** | date 格式不一致；_processing 状态安全性可改进 |
| `pages/statistics_page.dart` | **B** | strftime 使用正确但依赖 date 格式一致性；缺 loading |
| `pages/budget_page.dart` | **B** | 仅支持总预算；UI 实现清晰 |
| `pages/settings_page.dart` | **B+** | CRUD 完整；缺删最后一个账本保护；分类不可编辑 |
| `services/ocr_service.dart` | **B+** | 资源释放正确；金额匹配可优化 |
| `services/bill_parser.dart` | **B+** | 规则引擎合理，关键词库可扩展 |
| `services/anomaly_detector.dart` | **B+** | 检测逻辑合理；跨月边界同上 |
| `services/book_recommender.dart` | **A-** | 简洁高效 |
| `services/export_service.dart` | **B+** | 功能完整；可增加进度回调 |
| `services/import_service.dart` | **A-** | 错误处理完善、模板下载、去重策略 |
| `services/report_service.dart` | **B** | 日期过滤逻辑依赖 date 格式一致性 |
| `services/notification_service.dart` | **B+** | 智能提醒设计好；timezone 初始化正确 |
| `utils/app_state.dart` | **A-** | 简洁实用 |

---

## 六、修复优先级建议

| 优先级 | 编号 | 问题 | 预计工时 |
|--------|------|------|----------|
| P0（立即） | B2 | 跨月 13 月崩溃 | 5 min |
| P0（立即） | B1 | 统一 date 格式为 yyyy-MM-dd | 30 min |
| P1（本周） | S4 | home_page 加 try-catch | 15 min |
| P1（本周） | S5 | 禁删最后账本 | 10 min |
| P1（本周） | S6 | 添加暗色主题 | 20 min |
| P2（本月） | S1 | 页面重构使用 Model 类 | 4h |
| P2（本月） | S2 | 分类按账本隔离（表结构变更） | 2h |
| P2（本月） | I5 | 清理 csv 依赖 | 1 min |
| P3（下版本） | I1~I4 | Repository 层、状态管理、分类预算 | 1-2d |
