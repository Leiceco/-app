// 导入 dart:io 库，用于处理文件路径和 File 类（读取本地图片）
import 'dart:io';
// 导入 Flutter 的 Material 设计库，提供 UI 组件
import 'package:flutter/material.dart';
// 导入图片选择器插件，用于调用系统相机和相册
import 'package:image_picker/image_picker.dart';
// 导入国际化/日期格式化插件
import 'package:intl/intl.dart';
// 导入本地数据库辅助类
import '../database/database_helper.dart';
// 导入异常检测服务（用于检测超额等异常情况）
import '../services/anomaly_detector.dart';
// 导入账单文本解析服务（从文本中提取金额、分类等）
import '../services/bill_parser.dart';
// 导入账本推荐服务
import '../services/book_recommender.dart';
// 导入通知服务（记录活跃时间等）
import '../services/notification_service.dart';
// 导入 OCR 识别服务
import '../services/ocr_service.dart';
// 导入全局状态管理工具
import '../utils/app_state.dart';

// 定义 AddTransactionPage，继承自 StatefulWidget（有状态组件，UI会随数据变化而更新）
class AddTransactionPage extends StatefulWidget {
  // 构造函数，super.key 将 key 传递给父类 Widget
  const AddTransactionPage({super.key});

  // 重写 createState 方法，创建并返回对应的 State 实例
  @override
  State<AddTransactionPage> createState() => _AddTransactionPageState();
}

// 定义 State 类，下划线 _ 表示它是库私有的
class _AddTransactionPageState extends State<AddTransactionPage> {
  // 定义金额输入框的控制器，用于读取和监听输入内容
  final _amountCtrl = TextEditingController();
  // 定义备注输入框的控制器
  final _noteCtrl = TextEditingController();
  // 定义图片选择器实例
  final _picker = ImagePicker();
  // 定义 OCR 服务实例
  final _ocr = OCRService();

  // 交易类型，默认为 'expense'（支出）
  String _type = 'expense';
  // 当前选中的账本 ID，默认为 1
  int _bookId = 1;
  // 当前选中的分类 ID，默认为 1
  int _categoryId = 1;
  // 交易日期，默认为当前时间
  DateTime _date = DateTime.now();
  // 选择的图片文件，可为空
  File? _imageFile;
  // 是否正在处理（OCR识别中）的标志位
  bool _processing = false;

  // 支出分类列表
  List<Map<String, dynamic>> _expenseCategories = [];
  // 收入分类列表
  List<Map<String, dynamic>> _incomeCategories = [];
  // 账本列表
  List<Map<String, dynamic>> _books = [];
  bool _disposed = false;

  // 组件初始化时的生命周期方法
  @override
  void initState() {
    super.initState();
    // 监听全局状态变化，当 AppState 改变时重新加载元数据（分类、账本等）
    AppState.addListener(_onDataChanged);
    // 初始化时主动加载一次元数据
    _loadMeta();
  }

  void _onDataChanged() {
    if (_disposed || !mounted) return;
    _loadMeta();
  }

  // 加载元数据（分类和账本）的异步方法
  Future<void> _loadMeta() async {
    // 获取数据库实例
    final db = await DatabaseHelper.database;
    // 查询支出分类，按 sort_order 排序
    final ec = await db.query('categories',
        where: 'type=?', whereArgs: ['expense'], orderBy: 'sort_order');
    // 查询收入分类，按 sort_order 排序
    final ic = await db.query('categories',
        where: 'type=?', whereArgs: ['income'], orderBy: 'sort_order');
    // 查询所有账本
    final books = await db.query('account_books');

    // 调用推荐服务，获取推荐的账本 ID
    final recommendedId = await BookRecommender.recommend();

    // 检查组件是否还在树中（防止异步操作完成时组件已被销毁导致报错）
    if (mounted) {
      // 触发 UI 重建（使用 safeSetState 避免 InheritedWidget 停用断言）
      safeSetState(() {
        _expenseCategories = ec;
        _incomeCategories = ic;
        _books = books;
        if (_expenseCategories.isNotEmpty) {
          _categoryId = _expenseCategories.first['id'] as int;
        }
        if (recommendedId != null && books.any((b) => b['id'] == recommendedId)) {
          _bookId = recommendedId;
        } else if (_books.isNotEmpty) {
          _bookId = _books.first['id'] as int;
        }
      });
    }
  }

  // 从相机拍照选图的异步方法
  Future<void> _pickCamera() async {
    try {
      // 调用图片选择器，来源设为相机，限制最大宽度为 1920
      final img = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1920);
      // 如果成功获取图片且组件仍挂载
      if (img != null && mounted) {
        // 更新状态，保存图片文件，触发 UI 刷新
        setState(() => _imageFile = File(img.path));
        // 自动调用 OCR 识别方法
        _ocrBill();
      }
    } catch (e) {
      // 捕获异常（如用户拒绝相机权限）
      if (mounted) {
        // 显示错误提示 SnackBar
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('无法打开相机: $e')),
        );
      }
    }
  }

  // 从相册选图的异步方法
  Future<void> _pickGallery() async {
    try {
      // 调用图片选择器，来源设为相册，限制最大宽度为 1920
      final img = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1920);
      // 如果成功获取图片且组件仍挂载
      if (img != null && mounted) {
        // 更新状态，保存图片文件
        setState(() => _imageFile = File(img.path));
        // 自动调用 OCR 识别方法
        _ocrBill();
      }
    } catch (e) {
      // 捕获异常
      if (mounted) {
        // 显示错误提示
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('无法打开相册: $e')),
        );
      }
    }
  }

  // 执行 OCR 识别的异步方法
  Future<void> _ocrBill() async {
    // 如果没有选择图片，直接返回
    if (_imageFile == null) return;
    // 将处理状态设为 true，显示加载指示器
    setState(() => _processing = true);
    try {
      // 调用 OCR 服务的提取方法，传入图片文件
      final result = await _ocr.extractBillInfo(_imageFile!);
      // 如果异步操作完成后组件已不在树中，直接返回
      if (!mounted) return;
      // 如果识别结果包含金额
      if (result.amount != null) {
        // 将金额填入金额输入框，保留两位小数
        _amountCtrl.text = result.amount!.toStringAsFixed(2);
      }
      // 如果识别结果包含商户名
      if (result.merchant != null) {
        // 将商户名填入备注输入框
        _noteCtrl.text = result.merchant!;
      }
    } on OCRException catch (e) {
      // 捕获自定义的 OCR 异常
      if (mounted) {
        // 显示 OCR 特定的错误信息
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message)),
        );
      }
    } catch (e) {
      // 捕获其他未知异常
      if (mounted) {
        // 显示通用错误信息
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('识别失败: $e')),
        );
      }
    } finally {
      // 无论成功或失败，最后都要执行
      if (mounted) {
        // 将处理状态设为 false，隐藏加载指示器
        setState(() => _processing = false);
      }
    }
  }

  // 保存交易记录的异步方法
  Future<void> _save() async {
    // 尝试将输入的金额文本转换为 double 类型
    final amount = double.tryParse(_amountCtrl.text);
    // 如果金额为空或小于等于 0
    if (amount == null || amount <= 0) {
      if (mounted) {
        // 提示用户输入有效金额
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('请输入有效金额')));
      }
      return; // 终止方法
    }

    // 根据当前类型（支出/收入）获取对应的分类列表
    final catList = _type == 'expense' ? _expenseCategories : _incomeCategories;
    // 如果分类列表为空
    if (catList.isEmpty) {
      if (mounted) {
        // 提示分类未加载
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('分类数据未就绪，请稍后重试')));
      }
      // 尝试重新加载元数据
      _loadMeta();
      return; // 终止方法
    }

    // 在分类列表中查找当前选中的分类，如果找不到则使用列表的第一个分类
    final cat = catList.firstWhere(
            (c) => c['id'] == _categoryId,
        orElse: () => catList.first);

    try {
      // 获取数据库实例
      final db = await DatabaseHelper.database;
      // 向 'transactions' 表插入新记录
      await db.insert('transactions', {
        'book_id': _bookId, // 账本 ID
        'category_id': cat['id'], // 分类 ID
        'amount': amount, // 金额
        'type': _type, // 类型（支出/收入）
        'note': _noteCtrl.text, // 备注
        'date': DateFormat('yyyy-MM-dd').format(_date), // 格式化日期
        'ocr_image_path': _imageFile?.path ?? '', // OCR 图片路径，无则为空字符串
        'created_at': DateTime.now().toIso8601String(), // 创建时间
      });

      // 插入成功后，调用异常检测服务检查此笔记录是否异常
      final anomaly = await AnomalyDetector.check(
        bookId: _bookId,
        categoryId: cat['id'] as int,
        amount: amount,
        type: _type,
        date: DateFormat('yyyy-MM-dd').format(_date),
      );

      // 检查组件是否挂载
      if (mounted) {
        // 如果存在异常警告
        if (anomaly.hasWarning) {
          // 弹出异常提醒对话框
          _showAnomalyDialog(anomaly);
        } else {
          // 无异常，显示保存成功提示，持续 1 秒
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('记录成功'), duration: Duration(seconds: 1)));
        }
        // 清空金额和备注输入框
        _amountCtrl.clear();
        _noteCtrl.clear();
        // 重置部分状态
        setState(() {
          _imageFile = null; // 清除图片
          // 重置分类 ID 为当前列表的第一个
          if (catList.isNotEmpty) _categoryId = catList.first['id'] as int;
        });
        // 通知全局状态更新（其他页面可能需要刷新数据）
        AppState.notify();

        // 记录用户活跃时间，供智能通知服务使用
        NotificationService.recordActiveTime();
      }
    } catch (e) {
      // 捕获数据库插入等异常
      if (mounted) {
        // 显示保存失败提示
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('保存失败: $e')));
      }
    }
  }

  /// 智能解析：从文本中提取金额、类型、分类
  Future<void> _smartParse() async {
    // 检查组件是否挂载
    if (!mounted) return;

    // 获取备注输入框的文本，并去除首尾空格
    final text = _noteCtrl.text.trim();
    // 如果文本为空
    if (text.isEmpty) {
      if (mounted) {
        // 提示用户输入描述
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请在备注框中输入描述文字')),
        );
      }
      return; // 终止方法
    }

    // 调用账单解析器解析文本
    final parsed = BillParser.parse(text);

    // 如果解析结果无效（未能提取出有效信息）
    if (!parsed.isValid) {
      if (mounted) {
        // 提示用户识别失败
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未能识别金额，请手动输入或调整描述')),
        );
      }
      return; // 终止方法
    }

    // 自动填入解析出的金额，保留两位小数
    _amountCtrl.text = parsed.amount!.toStringAsFixed(2);

    // 如果解析出了类型，且与当前选择的类型不同
    if (parsed.type != null && parsed.type != _type) {
      // 更新交易类型状态
      setState(() => _type = parsed.type!);
    }

    // 如果解析出了分类提示
    if (parsed.categoryHint != null) {
      // 根据当前类型获取对应的分类列表
      final cats =
      _type == 'expense' ? _expenseCategories : _incomeCategories;
      // 在列表中查找名称匹配的分类
      final matched = cats.firstWhere(
            (c) => c['name'] == parsed.categoryHint,
        // 如果找不到，返回列表第一个，或者返回包含当前 ID 的默认 Map
        orElse: () => cats.isNotEmpty ? cats.first : {'id': _categoryId},
      );
      // 如果确实找到了名称匹配的分类
      if (matched['name'] == parsed.categoryHint) {
        // 更新选中的分类 ID
        setState(() => _categoryId = matched['id'] as int);
      }
    }

    // 解析完成，显示成功提示
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            // 拼接提示文本：金额 + 分类(若有) + 类型(若是收入)
            '✅ 已识别: ¥${parsed.amount!.toStringAsFixed(2)}'
                '${parsed.categoryHint != null ? ' → ${parsed.categoryHint}' : ''}'
                '${parsed.type == 'income' ? ' (收入)' : ''}',
          ),
          duration: const Duration(seconds: 2), // 提示持续 2 秒
        ),
      );
    }
  }

  /// 显示异常警告弹窗
  void _showAnomalyDialog(AnomalyResult anomaly) {
    // 显示对话框
    showDialog(
      context: context,
      // 对话框构建器
      builder: (ctx) => AlertDialog(
        // 对话框标题，包含一个警告图标和文本
        title: const Row(children: [
          Icon(Icons.warning_amber, color: Colors.orange),
          SizedBox(width: 8),
          Text('记账提醒'),
        ]),
        // 对话框内容，可滚动
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min, // 高度自适应
            crossAxisAlignment: CrossAxisAlignment.start, // 左对齐
            // 遍历异常警告列表，生成 Text 组件
            children: anomaly.warnings
                .map((w) => Padding(
              padding: const EdgeInsets.only(bottom: 8), // 底部间距
              child: Text(w, style: const TextStyle(fontSize: 14)),
            ))
                .toList(),
          ),
        ),
        // 底部操作按钮
        actions: [
          // "仍然保存" 按钮
          TextButton(
            onPressed: () => Navigator.pop(ctx), // 关闭对话框
            child: const Text('仍然保存'),
          ),
          // "知道了" 按钮（主要操作）
          FilledButton(
            onPressed: () => Navigator.pop(ctx), // 关闭对话框
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  // 构建 UI 界面
  @override
  Widget build(BuildContext context) {
    // 根据当前交易类型，获取对应的分类列表，供 UI 使用
    final cats = _type == 'expense' ? _expenseCategories : _incomeCategories;
    // 返回脚手架组件
    return Scaffold(
      // 顶部应用栏
      appBar: AppBar(title: const Text('记一笔')),
      // 主体内容，使用 SingleChildScrollView 防止键盘弹出时内容溢出
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16), // 内边距 16
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, // 子组件交叉轴拉伸
          children: [
            // 1. 类型切换（分段按钮）
            SegmentedButton<String>(
              segments: const [
                // 支出段
                ButtonSegment(value: 'expense', label: Text('支出')),
                // 收入段
                ButtonSegment(value: 'income', label: Text('收入')),
              ],
              // 当前选中的值集合
              selected: {_type},
              // 选择变化时的回调
              onSelectionChanged: (v) => setState(() {
                _type = v.first; // 更新类型为选中的第一个值
                // 切换类型时，重置分类 ID 为新类型列表的第一个
                if (cats.isNotEmpty) _categoryId = cats.first['id'] as int;
              }),
            ),
            const SizedBox(height: 16), // 垂直间距

            // 2. 账本选择
            InputDecorator(
              // 输入装饰器，提供标签和边框
              decoration: const InputDecoration(labelText: '账本', border: OutlineInputBorder()),
              child: DropdownButtonHideUnderline( // 隐藏下拉框默认的下划线
                child: DropdownButton<int>(
                  // 当前选中的值，如果 _books 中不存在 _bookId 则设为 null
                  value: _books.any((b) => b['id'] == _bookId) ? _bookId : null,
                  isExpanded: true, // 撑满宽度
                  isDense: true, // 紧凑模式
                  // 生成下拉菜单项
                  items: _books.map((b) => DropdownMenuItem(
                      value: b['id'] as int, child: Text(b['name'] as String))).toList(),
                  // 选中项变化时的回调
                  onChanged: (v) => setState(() => _bookId = v!),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // 3. 金额输入框
            TextField(
              controller: _amountCtrl, // 绑定控制器
              // 键盘类型为数字，支持小数点
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: '金额', // 标签
                prefixText: '¥ ', // 前缀文本
                border: OutlineInputBorder(), // 外边框
              ),
            ),
            const SizedBox(height: 12),

            // 4. 分类选择（流式布局，自动换行）
            Wrap(
              spacing: 8, // 水平间距
              runSpacing: 8, // 垂直间距
              // 生成选择芯片
              children: cats.map((c) => ChoiceChip(
                label: Text(c['name'] as String), // 分类名称
                selected: _categoryId == (c['id'] as int), // 是否选中
                onSelected: (_) => setState(() => _categoryId = c['id'] as int), // 点击选中
              )).toList(),
            ),
            const SizedBox(height: 12),

            // 5. 日期选择
            InkWell(
              // 点击事件
              onTap: () async {
                // 显示日期选择器
                final d = await showDatePicker(
                  context: context,
                  initialDate: _date, // 初始日期
                  firstDate: DateTime(2000), // 可选最早日期
                  lastDate: DateTime(2100), // 可选最晚日期
                );
                // 如果用户选择了日期（未取消）
                if (d != null) setState(() => _date = d);
              },
              child: InputDecorator(
                // 装饰器，显示日期文本
                decoration: const InputDecoration(labelText: '日期', border: OutlineInputBorder()),
                // 格式化显示日期：年年年年-月月-日日
                child: Text('${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}'),
              ),
            ),
            const SizedBox(height: 12),

            // 6. 备注输入框 + 智能解析按钮
            Row(
              crossAxisAlignment: CrossAxisAlignment.start, // 顶部对齐
              children: [
                // 备注输入框，占据剩余空间
                Expanded(
                  child: TextField(
                    controller: _noteCtrl, // 绑定控制器
                    decoration: const InputDecoration(
                      labelText: '备注',
                      hintText: '输入描述，如"食堂午饭18元"', // 提示文本
                      border: OutlineInputBorder(),
                    ),
                    maxLines: 2, // 最多显示两行
                  ),
                ),
                const SizedBox(width: 4), // 水平间距
                // 智能解析按钮列
                Column(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.auto_awesome), // 图标
                      tooltip: '智能解析', // 长按提示
                      color: Colors.deepPurple, // 颜色
                      onPressed: _smartParse, // 点击触发智能解析
                      style: IconButton.styleFrom(
                        // 设置背景色，带透明度
                        backgroundColor: Colors.deepPurple.withValues(alpha: 0.1),
                      ),
                    ),
                    // 按钮下方的文字说明
                    const Text('解析',
                        style: TextStyle(fontSize: 10, color: Colors.deepPurple)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),

            // 7. 拍照 OCR / 相册选择按钮
            Row(
              children: [
                // 拍照按钮
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.camera_alt), // 相机图标
                    label: const Text('拍照识别'),
                    onPressed: _pickCamera, // 触发拍照
                  ),
                ),
                const SizedBox(width: 12), // 水平间距
                // 相册按钮
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.photo_library), // 相册图标
                    label: const Text('相册选择'),
                    onPressed: _pickGallery, // 触发相册选取
                  ),
                ),
              ],
            ),
            // 如果选择了图片，则显示图片预览区域
            if (_imageFile != null) ...[
              const SizedBox(height: 12),
              ClipRRect( // 圆角矩形裁剪
                borderRadius: BorderRadius.circular(8),
                child: _processing
                // 如果正在处理，显示加载指示器
                    ? const SizedBox(height: 150, child: Center(child: CircularProgressIndicator()))
                // 处理完成，显示图片
                    : Image.file(_imageFile!, height: 200, fit: BoxFit.cover),
              ),
            ],
            const SizedBox(height: 24), // 底部大间距

            // 8. 保存按钮
            FilledButton.icon(
              onPressed: _save, // 触发保存逻辑
              icon: const Icon(Icons.check), // 对勾图标
              label: const Text('保存记录'), // 按钮文本
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14), // 垂直内边距，使按钮更高
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 组件销毁时的生命周期方法
  @override
  void dispose() {
    _disposed = true;
    // 移除全局状态监听器，防止内存泄漏
    AppState.removeListener(_onDataChanged);
    // 释放金额控制器
    _amountCtrl.dispose();
    // 释放备注控制器
    _noteCtrl.dispose();
    // 释放 OCR 服务资源
    _ocr.dispose();
    // 调用父类的 dispose 方法
    super.dispose();
  }
}
