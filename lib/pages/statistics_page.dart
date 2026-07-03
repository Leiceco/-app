import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import '../database/database_helper.dart';
import '../services/export_service.dart';
import '../services/import_service.dart';
import '../utils/app_state.dart';

class StatisticsPage extends StatefulWidget {
  const StatisticsPage({super.key});
  @override
  State<StatisticsPage> createState() => _StatisticsPageState();
}

class _StatisticsPageState extends State<StatisticsPage> {
  String _period = 'month';
  DateTime _currentMonth = DateTime.now();
  int _currentYear = DateTime.now().year;
  int _bookId = 1;

  double _totalExpense = 0;
  double _totalIncome = 0;
  List<PieChartSectionData> _pieSections = [];
  List<BarChartGroupData> _barGroups = [];
  Map<String, double> _categoryData = {};
  List<Map<String, dynamic>> _books = [];

  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    AppState.addListener(_onDataChanged);
    _loadMeta();
  }

  @override
  void dispose() {
    _disposed = true;
    AppState.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (_disposed || !mounted) return;
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final db = await DatabaseHelper.database;
    final books = await db.query('account_books');
    if (mounted) {
      safeSetState(() {
        _books = books;
        if (_books.isNotEmpty &&
            !_books.any((b) => b['id'] == _bookId)) {
          _bookId = _books.first['id'] as int;
        }
      });
      _loadStats();
    }
  }

  Future<void> _loadStats() async {
    final db = await DatabaseHelper.database;
    String start, end;

    if (_period == 'month') {
      start = DateFormat('yyyy-MM-dd').format(
        DateTime(_currentMonth.year, _currentMonth.month, 1));
      // DateTime(month+1, day=0) = 当月最后一天
      end = DateFormat('yyyy-MM-dd').format(
        DateTime(_currentMonth.year, _currentMonth.month + 1, 0));
    } else {
      start = DateFormat('yyyy-MM-dd').format(DateTime(_currentYear, 1, 1));
      end = DateFormat('yyyy-MM-dd').format(DateTime(_currentYear, 12, 31));
    }

    final totals = await db.rawQuery(
      '''SELECT type, COALESCE(SUM(amount),0) as total
         FROM transactions WHERE date>=? AND date<=? AND book_id=?
         GROUP BY type''',
      [start, end, _bookId],
    );

    final catData = await db.rawQuery(
      '''SELECT c.name, c.icon, t.type, SUM(t.amount) as total
         FROM transactions t JOIN categories c ON t.category_id=c.id
         WHERE t.date>=? AND t.date<=? AND t.type='expense' AND t.book_id=?
         GROUP BY t.category_id ORDER BY total DESC''',
      [start, end, _bookId],
    );

    // monthly bar chart
    List<Map<String, dynamic>> monthlyBars;
    if (_period == 'year') {
      monthlyBars = await db.rawQuery(
        '''SELECT strftime('%m', date) as month, type, SUM(amount) as total
           FROM transactions WHERE date>=? AND date<=? AND book_id=?
           GROUP BY month, type ORDER BY month''',
        [start, end, _bookId],
      );
    } else {
      monthlyBars = await db.rawQuery(
        '''SELECT strftime('%d', date) as day, type, SUM(amount) as total
           FROM transactions WHERE date>=? AND date<=? AND book_id=?
           GROUP BY day, type ORDER BY day''',
        [start, end, _bookId],
      );
    }

    if (mounted) {
      double exp = 0, inc = 0;
      for (var t in totals) {
        if (t['type'] == 'expense') exp = (t['total'] as num).toDouble();
        if (t['type'] == 'income') inc = (t['total'] as num).toDouble();
      }

      final colors = [
        Colors.red, Colors.orange, Colors.amber, Colors.green,
        Colors.teal, Colors.blue, Colors.indigo, Colors.purple,
        Colors.brown, Colors.blueGrey,
      ];
      final pieSections = <PieChartSectionData>[];
      for (int i = 0; i < catData.length; i++) {
        final total = (catData[i]['total'] as num).toDouble();
        if (total == 0) continue;
        pieSections.add(PieChartSectionData(
          value: total,
          title: exp > 0 ? '${(total / exp * 100).toStringAsFixed(0)}%' : '0%',
          color: colors[i % colors.length],
          radius: 50,
          titleStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
        ));
      }

      safeSetState(() {
        _totalExpense = exp;
        _totalIncome = inc;
        _pieSections = pieSections;
        _categoryData = {
          for (var c in catData)
            '${c['name']}|${c['icon']}': (c['total'] as num).toDouble()
        };

        // build bars
        final bars = <BarChartGroupData>[];
        final expMap = <int, double>{};
        final incMap = <int, double>{};
        final isYear = _period == 'year';
        for (var r in monthlyBars) {
          final key = int.parse((isYear ? r['month'] : r['day']) as String);
          if (r['type'] == 'expense') expMap[key] = (r['total'] as num).toDouble();
          if (r['type'] == 'income') incMap[key] = (r['total'] as num).toDouble();
        }
        final maxKey = isYear ? 12 : DateTime(_currentMonth.year, _currentMonth.month + 1, 0).day;
        for (int i = 1; i <= maxKey; i++) {
          bars.add(BarChartGroupData(x: i, barRods: [
            BarChartRodData(toY: expMap[i] ?? 0, color: Colors.red.shade300, width: isYear ? 6 : 4),
            BarChartRodData(toY: incMap[i] ?? 0, color: Colors.green.shade300, width: isYear ? 6 : 4),
          ]));
        }
        _barGroups = bars;
      });
    }
  }

  Future<void> _exportExcel() async {
    final book = _books.firstWhere(
      (b) => b['id'] == _bookId,
      orElse: () => {'name': '账单'},
    );
    final bookName = book['name'] as String? ?? '账单';

    try {
      final path = await ExportService.exportToExcel(
        bookId: _bookId,
        bookName: bookName,
      );
      if (path == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前账本无数据，无法导出')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败: $e')),
        );
      }
    }
  }

  /// 导入弹窗：格式说明 + 模板下载 + 文件选择 + 策略选择
  Future<void> _importExcel() async {
    bool skipDuplicates = true; // 默认跳过重复

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('导入 Excel 账单'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 格式说明
                const Text('📋 Excel 列格式要求',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                _buildFormatTable(),
                const SizedBox(height: 16),

                // 模板下载
                OutlinedButton.icon(
                  icon: const Icon(Icons.download, size: 18),
                  label: const Text('下载模板'),
                  onPressed: () => ImportService.downloadTemplate(),
                ),
                const SizedBox(height: 16),

                // 去重策略
                const Text('⚙️ 重复处理',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Expanded(
                      child: RadioListTile<bool>(
                        title: const Text('跳过重复', style: TextStyle(fontSize: 13)),
                        value: true,
                        groupValue: skipDuplicates,
                        onChanged: (v) =>
                            setDialogState(() => skipDuplicates = v!),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                    Expanded(
                      child: RadioListTile<bool>(
                        title: const Text('覆盖更新', style: TextStyle(fontSize: 13)),
                        value: false,
                        groupValue: skipDuplicates,
                        onChanged: (v) =>
                            setDialogState(() => skipDuplicates = v!),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '重复判断: 同一账本下「日期+类型+分类+金额」完全相同',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('关闭'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.file_open, size: 18),
              label: const Text('选择文件'),
              onPressed: () async {
                // 关闭弹窗，选择文件后执行导入
                Navigator.pop(ctx, true);
              },
            ),
          ],
        ),
      ),
    );

    if (result != true) return;

    // 选择文件
    try {
      final pickResult = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        withData: false,
        withReadStream: false,
      );
      if (pickResult == null || pickResult.files.isEmpty) return;

      final filePath = pickResult.files.single.path;
      if (filePath == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('无法获取文件路径')),
          );
        }
        return;
      }

      // 显示处理中
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(children: [
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Text('正在导入...'),
            ]),
            duration: Duration(seconds: 1),
          ),
        );
      }

      // 执行导入
      final importResult = await ImportService.importFromFile(
        filePath: filePath,
        skipDuplicates: skipDuplicates,
      );

      // 刷新数据
      AppState.notify();

      // 展示结果
      if (mounted) {
        _showImportResult(importResult);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败: $e')),
        );
      }
    }
  }

  /// 显示导入结果统计
  void _showImportResult(ImportResult result) {
    final hasErrors = result.errors.isNotEmpty;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(
              hasErrors ? Icons.warning_amber : Icons.check_circle,
              color: hasErrors ? Colors.orange : Colors.green,
            ),
            const SizedBox(width: 8),
            const Text('导入完成'),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(result.summary(), style: const TextStyle(fontSize: 15)),
              if (result.success > 0) ...[
                const SizedBox(height: 4),
                Text('✅ 成功: ${result.success} 条',
                    style: const TextStyle(color: Colors.green)),
              ],
              if (result.skipped > 0) ...[
                const SizedBox(height: 4),
                Text('⏭️  跳过: ${result.skipped} 条（重复）',
                    style: const TextStyle(color: Colors.orange)),
              ],
              if (result.newBooks > 0) ...[
                const SizedBox(height: 4),
                Text('📚 新建账本: ${result.newBooks} 个',
                    style: const TextStyle(color: Colors.blue)),
              ],
              if (hasErrors) ...[
                const Divider(height: 24),
                Text('⚠️ 以下行有错误:',
                    style: TextStyle(
                        fontWeight: FontWeight.bold, color: Colors.red.shade700)),
                const SizedBox(height: 4),
                ...result.errors.take(8).map((e) => Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(e,
                          style: const TextStyle(fontSize: 12, color: Colors.red)),
                    )),
                if (result.errors.length > 8)
                  Text('... 还有 ${result.errors.length - 8} 条错误',
                      style:
                          const TextStyle(fontSize: 12, color: Colors.red)),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }

  /// 构建格式说明表格
  Widget _buildFormatTable() {
    final rows = [
      ['账本名称', '必填', '如"日常账本"，不存在则自动创建'],
      ['日期', '必填', 'yyyy-MM-dd，如 2026-06-20'],
      ['类型', '必填', '支出 或 收入'],
      ['分类', '必填', '如"餐饮"，不存在则自动创建'],
      ['金额', '必填', '数字，如 35.50'],
      ['备注', '选填', '任意文字说明'],
    ];

    return Table(
      border: TableBorder.all(color: Colors.grey.shade300),
      columnWidths: const {
        0: FixedColumnWidth(70),
        1: FixedColumnWidth(46),
        2: FlexColumnWidth(),
      },
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        // 表头
        TableRow(
          decoration: BoxDecoration(color: Colors.blue.shade50),
          children: const [
            _TblCell('列名', bold: true),
            _TblCell('必填', bold: true),
            _TblCell('说明', bold: true),
          ],
        ),
        // 数据
        ...rows.map((r) => TableRow(
              children: [
                _TblCell(r[0]),
                _TblCell(r[1], color: r[1] == '必填' ? Colors.red : Colors.grey),
                _TblCell(r[2]),
              ],
            )),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00');

    return Scaffold(
      appBar: AppBar(
        title: const Text('统计分析'),
        actions: [
          IconButton(
            icon: const Icon(Icons.file_upload),
            tooltip: '导入 Excel',
            onPressed: _importExcel,
          ),
          IconButton(
            icon: const Icon(Icons.file_download),
            tooltip: '导出 Excel',
            onPressed: _exportExcel,
          ),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'month', label: Text('月')),
              ButtonSegment(value: 'year', label: Text('年')),
            ],
            selected: {_period},
            onSelectionChanged: (v) {
              setState(() => _period = v.first);
              _loadStats();
            },
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadStats,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          // 账本选择
          if (_books.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: '账本',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<int>(
                    value: _books.any((b) => b['id'] == _bookId) ? _bookId : null,
                    isExpanded: true,
                    isDense: true,
                    items: _books
                        .map((b) => DropdownMenuItem(
                            value: b['id'] as int, child: Text(b['name'] as String)))
                        .toList(),
                    onChanged: (v) {
                      setState(() => _bookId = v!);
                      _loadStats();
                    },
                  ),
                ),
              ),
            ),
          // period switcher
          if (_period == 'month')
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () {
                      setState(() {
                        // 安全处理 1 月 → 上年 12 月
                        if (_currentMonth.month == 1) {
                          _currentMonth = DateTime(_currentMonth.year - 1, 12);
                        } else {
                          _currentMonth = DateTime(
                              _currentMonth.year, _currentMonth.month - 1);
                        }
                      });
                      _loadStats();
                    }),
                Text('${_currentMonth.year}年${_currentMonth.month}月',
                    style: Theme.of(context).textTheme.titleMedium),
                IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () {
                      setState(() {
                        // 安全处理 12 月 → 下年 1 月
                        if (_currentMonth.month == 12) {
                          _currentMonth = DateTime(_currentMonth.year + 1, 1);
                        } else {
                          _currentMonth = DateTime(
                              _currentMonth.year, _currentMonth.month + 1);
                        }
                      });
                      _loadStats();
                    }),
              ],
            )
          else
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                    icon: const Icon(Icons.chevron_left),
                    onPressed: () {
                      setState(() => _currentYear--);
                      _loadStats();
                    }),
                Text('$_currentYear年', style: Theme.of(context).textTheme.titleMedium),
                IconButton(
                    icon: const Icon(Icons.chevron_right),
                    onPressed: () {
                      setState(() => _currentYear++);
                      _loadStats();
                    }),
              ],
            ),
          const SizedBox(height: 16),
          // 收支汇总
          Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      Text('支出', style: Theme.of(context).textTheme.bodySmall),
                      Text('¥${fmt.format(_totalExpense)}',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.red)),
                    ]),
                  ),
                ),
              ),
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      Text('收入', style: Theme.of(context).textTheme.bodySmall),
                      Text('¥${fmt.format(_totalIncome)}',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.green)),
                    ]),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 饼图
          if (_pieSections.isNotEmpty) ...[
            Text('支出构成', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SizedBox(
              height: 220,
              child: PieChart(PieChartData(
                sections: _pieSections,
                centerSpaceRadius: 40,
                sectionsSpace: 2,
              )),
            ),
            ..._categoryData.entries.map((e) {
              final parts = e.key.split('|');
              return ListTile(
                title: Text(parts[0]),
                trailing: Text('¥${fmt.format(e.value)}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
              );
            }),
            const SizedBox(height: 16),
          ],
          // 柱状图
          if (_barGroups.isNotEmpty) ...[
            Text(_period == 'month' ? '每日收支' : '每月收支',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            SizedBox(
              height: 200,
              child: BarChart(BarChartData(
                barGroups: _barGroups,
                gridData: const FlGridData(show: false),
                titlesData: FlTitlesData(
                  bottomTitles: AxisTitles(sideTitles: SideTitles(
                    showTitles: true,
                    getTitlesWidget: (v, _) => Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('${v.toInt()}', style: const TextStyle(fontSize: 10)),
                    ),
                    reservedSize: 28,
                  )),
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                ),
                borderData: FlBorderData(show: false),
              )),
            ),
          ],
        ]),
      ),
    );
  }
}

/// 表格单元格（用于格式说明）
class _TblCell extends StatelessWidget {
  final String text;
  final bool bold;
  final Color? color;
  const _TblCell(this.text, {this.bold = false, this.color});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          color: color,
        ),
      ),
    );
  }
}
