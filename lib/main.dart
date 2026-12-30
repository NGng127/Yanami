import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:async';

void _scheduleControllerDispose(Iterable<ChangeNotifier?> controllers) {
  Future<void>.delayed(const Duration(milliseconds: 400), () {
    for (final controller in controllers) {
      controller?.dispose();
    }
  });
}

/// 把「观看时间记录」统一成 [{'start': 'yyyy-MM-dd', 'end': 'yyyy-MM-dd'}]。
/// 记录级和分卷级共用同一结构；空段直接丢弃。
List<Map<String, String>> _normalizeSessions(dynamic raw) {
  final result = <Map<String, String>>[];
  if (raw is! List) return result;
  for (final session in raw) {
    if (session is! Map) continue;
    final start = session['start']?.toString().trim() ?? '';
    final end = session['end']?.toString().trim() ?? '';
    if (start.isEmpty && end.isEmpty) continue;
    result.add({'start': start, 'end': end});
  }
  return result;
}

String _formatYmd(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

DateTime? _parseYmd(String raw) {
  final parsed = DateTime.tryParse(raw.trim());
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}

void main() => runApp(const MyApp());

class ThemeController extends ChangeNotifier {
  bool isDarkMode = false;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    isDarkMode = prefs.getBool('dark_mode') ?? false;
    notifyListeners();
  }

  Future<void> setDarkMode(bool value) async {
    isDarkMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dark_mode', value);
  }
}

final ThemeController themeController = ThemeController();

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    themeController.load();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: themeController,
      builder: (context, _) {
        return MaterialApp(
          title: 'Yanami',
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          locale: const Locale('zh', 'CN'),
          themeMode: themeController.isDarkMode ? ThemeMode.dark : ThemeMode.light,
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF366CB6)),
            useMaterial3: true,
          ),
          darkTheme: ThemeData(
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF366CB6),
              brightness: Brightness.dark,
            ),
            useMaterial3: true,
          ),
          home: const MainScreen(),
        );
      },
    );
  }
}

// ==================== 主界面 ====================
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;
  final GlobalKey<AnimeRecordPageState> _recordKey = GlobalKey();
  final GlobalKey<ProfilePageState> _profileKey = GlobalKey();
  late final List<Widget> _pages;

  @override
  void initState() {
    super.initState();
    _pages = [const HomePage(), AnimeRecordPage(key: _recordKey), ProfilePage(key: _profileKey)];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Yanami'),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: _currentIndex == 1
            ? [
                PopupMenuButton<String>(
                  icon: const Icon(Icons.sort),
                  tooltip: '排序方式',
                  onSelected: (value) => _recordKey.currentState?.setSortMode(value),
                  itemBuilder: (context) => const [
                    PopupMenuItem(value: 'startAsc', child: Text('按观看时间正序')),
                    PopupMenuItem(value: 'startDesc', child: Text('按观看时间倒序')),
                    PopupMenuItem(value: 'endAsc', child: Text('按结束时间正序')),
                    PopupMenuItem(value: 'endDesc', child: Text('按结束时间倒序')),
                  ],
                ),
              ]
            : null,
      ),
      body: _pages[_currentIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        onDestinationSelected: (index) {
          setState(() => _currentIndex = index);
          if (index == 2) {
            _profileKey.currentState?.loadHeatmapData();
            _profileKey.currentState?.loadProfileData();
          }
        },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '首页'),
          NavigationDestination(icon: Icon(Icons.list_alt_outlined), selectedIcon: Icon(Icons.list_alt), label: '记录'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '个人界面'),
        ],
      ),
    );
  }
}

// ==================== Bangumi 搜索 ====================
Future<List<Map<String, dynamic>>> searchBangumi(String keyword, {int type = 2}) async {
  try {
    final response = await http.post(
      Uri.parse('https://bgmapi.anibt.net/v0/search/subjects?limit=20'),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'User-Agent': 'NGng127/YanamiApp/1.0 (https://github.com/NGng127)',
      },
      body: jsonEncode({'keyword': keyword, 'filter': {'type': [type]}}),
    ).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) return [];
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    final rawList = data is Map ? data['data'] : null;
    if (rawList is! List) return [];
    return rawList.whereType<Map>().map<Map<String, dynamic>>((item) {
      final images = item['images'] is Map ? Map<String, dynamic>.from(item['images']) : <String, dynamic>{};
      final rating = item['rating'] is Map ? Map<String, dynamic>.from(item['rating']) : <String, dynamic>{};
      final cn = item['name_cn']?.toString().trim() ?? '';
      final name = cn.isNotEmpty ? cn : (item['name']?.toString() ?? '未知');
      var img = (images['large'] ?? images['common'] ?? '').toString();
      if (img.isNotEmpty) img = img.replaceAll('lain.bgm.tv', 'bgmimg.anibt.net').replaceAll('http://', 'https://');
      return {
        'title': name,
        'original': item['name']?.toString() ?? '',
        'cover': img,
        'description': item['summary']?.toString() ?? '',
        'date': item['date']?.toString() ?? '',
        'score': double.tryParse((rating['score'] ?? 0).toString()) ?? 0,
        'rank': int.tryParse((item['rank'] ?? 0).toString()) ?? 0,
      };
    }).toList();
  } catch (e) {
    debugPrint('Bangumi 搜索失败: $e');
    return [];
  }
}

// ==================== 页面一：首页 ====================
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<Map<String, dynamic>> _animeList = [];
  bool _isLoading = false;
  String? _errorMessage;
  int _selectedYear = DateTime.now().year;
  int _selectedQuarter = _getCurrentQuarter(DateTime.now().month);

  static int _getCurrentQuarter(int month) {
    if (month <= 3) return 1;
    if (month <= 6) return 4;
    if (month <= 9) return 7;
    return 10;
  }

  String _getSeasonName(int quarter) {
    switch (quarter) {
      case 1: return '冬季';
      case 4: return '春季';
      case 7: return '夏季';
      case 10: return '秋季';
      default: return '';
    }
  }

  String _getDataFileUrl() {
    final monthStr = _selectedQuarter.toString().padLeft(2, '0');
    return 'https://acgntaiwan.github.io/Anime-List/anime-data/anime$_selectedYear.$monthStr.json';
  }

  Future<void> _fetchRecommendations() async {
    if (!mounted) return;
    setState(() { _isLoading = true; _errorMessage = null; _animeList = []; });
    try {
      final response = await http.get(Uri.parse(_getDataFileUrl()), headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is! List) throw const FormatException('季度数据格式错误');
        final List<dynamic> data = decoded;
        if (!mounted) return;
        setState(() {
          _animeList = data.map<Map<String, dynamic>>((item) => {
            'title': item['name'] ?? '未知',
            'cover': item['img'] ?? '',
            'description': item['description'] ?? '暂无简介',
            'premiereDate': item['date'] ?? '',
            'studio': item['originalName'] ?? item['nameInJpn'] ?? '',
            'genre': item['carrier'] ?? '',
          }).toList();
          _isLoading = false;
        });
      } else {
        if (!mounted) return;
        setState(() { _isLoading = false; _errorMessage = '这个季度暂时没有数据 (${response.statusCode})'; });
      }
    } on TimeoutException {
      if (!mounted) return;
      setState(() { _isLoading = false; _errorMessage = '网络超时，请重试'; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _isLoading = false; _errorMessage = '网络错误：$e'; });
    }
  }

  void _showYearQuarterPicker() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => StatefulBuilder(
        builder: (context, setStateSheet) => Container(
          padding: const EdgeInsets.all(16),
          height: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('选择年份和季度', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  itemCount: 10,
                  itemBuilder: (context, index) {
                    int year = DateTime.now().year + 1 - index;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('$year 年', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                          const SizedBox(height: 6),
                          Row(children: [
                            _buildQuarterButton(year, 1, '冬季', setStateSheet),
                            _buildQuarterButton(year, 4, '春季', setStateSheet),
                            _buildQuarterButton(year, 7, '夏季', setStateSheet),
                            _buildQuarterButton(year, 10, '秋季', setStateSheet),
                          ]),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuarterButton(int year, int quarter, String name, StateSetter setStateSheet) {
    bool isSelected = (_selectedYear == year && _selectedQuarter == quarter);
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: ElevatedButton(
          onPressed: () {
            setState(() { _selectedYear = year; _selectedQuarter = quarter; _animeList = []; _errorMessage = null; });
            setStateSheet(() {});
            Navigator.pop(context);
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: isSelected ? const Color(0xFF366CB6) : cs.surfaceContainerHighest,
            foregroundColor: isSelected ? Colors.white : cs.onSurface,
            padding: const EdgeInsets.symmetric(vertical: 8),
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: Text(name, style: const TextStyle(fontSize: 13)),
        ),
      ),
    );
  }

  void _changeQuarter(bool isNext) {
    setState(() {
      if (isNext) {
        if (_selectedQuarter == 10) { _selectedQuarter = 1; _selectedYear++; }
        else { _selectedQuarter += 3; }
      } else {
        if (_selectedQuarter == 1) { _selectedQuarter = 10; _selectedYear--; }
        else { _selectedQuarter -= 3; }
      }
      _animeList = [];
      _errorMessage = null;
    });
  }

  Future<void> _showSearchDialog() async {
    final TextEditingController searchCtrl = TextEditingController();
    List<Map<String, dynamic>> results = [];
    bool isSearching = false;
    String? error;
    Map<String, dynamic>? selectedItem;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setStateSearch) {
          Future<void> doSearch() async {
            final keyword = searchCtrl.text.trim();
            if (keyword.isEmpty || isSearching) return;
            setStateSearch(() {
              isSearching = true;
              error = null;
              results = [];
              selectedItem = null;
            });
            final r = await searchBangumi(keyword, type: 2);
            if (!dialogContext.mounted) return;
            setStateSearch(() {
              results = r;
              isSearching = false;
              error = r.isEmpty ? '没找到相关番剧，试试别的关键词' : null;
            });
          }

          Widget buildSearchResults() {
            return Column(
              children: [
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: searchCtrl,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: '输入番剧名字',
                        border: OutlineInputBorder(),
                      ),
                      onSubmitted: (_) => doSearch(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: isSearching ? null : doSearch,
                    child: isSearching
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('搜索'),
                  ),
                ]),
                const SizedBox(height: 12),
                if (error != null)
                  Text(
                    error!,
                    style: const TextStyle(color: Colors.red, fontSize: 13),
                  ),
                Expanded(
                  child: results.isEmpty
                      ? Center(
                          child: Text(
                            isSearching ? '搜索中...' : '输入名字后点搜索',
                            style: const TextStyle(color: Colors.grey),
                            textAlign: TextAlign.center,
                          ),
                        )
                      : ListView.builder(
                          itemCount: results.length,
                          itemBuilder: (context, index) {
                            final item = results[index];
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: item['cover'].toString().isNotEmpty
                                    ? ClipRRect(
                                        borderRadius: BorderRadius.circular(4),
                                        child: Image.network(
                                          item['cover'],
                                          width: 45,
                                          height: 60,
                                          fit: BoxFit.cover,
                                          cacheWidth: 135,
                                          cacheHeight: 180,
                                          headers: const {
                                            'Referer': 'https://bgm.tv/',
                                            'User-Agent': 'Mozilla/5.0',
                                          },
                                          errorBuilder: (c, e, s) =>
                                              const Icon(Icons.image, size: 30, color: Colors.grey),
                                        ),
                                      )
                                    : const Icon(Icons.image, size: 30, color: Colors.grey),
                                title: Text(
                                  item['title']?.toString() ?? '未知',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  '${item['date'] ?? ''}   ★ ${item['score'] ?? 0}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                onTap: () {
                                  setStateSearch(() => selectedItem = item);
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          }

          Widget buildDetail(Map<String, dynamic> anime) {
            final coverUrl = anime['cover']?.toString() ?? '';
            final cs = Theme.of(context).colorScheme;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  IconButton(
                    tooltip: '返回搜索结果',
                    icon: const Icon(Icons.arrow_back),
                    onPressed: () => setStateSearch(() => selectedItem = null),
                  ),
                  const Expanded(
                    child: Text(
                      '番剧详情',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                ]),
                const SizedBox(height: 8),
                SizedBox(
                  height: 500,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: coverUrl.isNotEmpty
                                  ? Image.network(
                                      coverUrl,
                                      width: 120,
                                      height: 170,
                                      fit: BoxFit.cover,
                                      cacheWidth: 360,
                                      cacheHeight: 510,
                                      headers: const {
                                        'Referer': 'https://bgm.tv/',
                                        'User-Agent': 'Mozilla/5.0',
                                      },
                                      loadingBuilder: (context, child, progress) {
                                        if (progress == null) return child;
                                        return Container(
                                          width: 120,
                                          height: 170,
                                          alignment: Alignment.center,
                                          color: cs.surfaceContainerHighest,
                                          child: const SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: CircularProgressIndicator(strokeWidth: 2),
                                          ),
                                        );
                                      },
                                      errorBuilder: (c, e, s) => Container(
                                        width: 120,
                                        height: 170,
                                        color: cs.surfaceContainerHighest,
                                        child: const Icon(Icons.image, size: 50),
                                      ),
                                    )
                                  : Container(
                                      width: 120,
                                      height: 170,
                                      color: cs.surfaceContainerHighest,
                                      child: const Icon(Icons.image, size: 50),
                                    ),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    anime['title']?.toString() ?? '未知',
                                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 6),
                                  if ((anime['original'] ?? '').toString().isNotEmpty)
                                    Text(
                                      anime['original'].toString(),
                                      style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                                    ),
                                  const SizedBox(height: 12),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if ((anime['date'] ?? '').toString().isNotEmpty)
                                        _buildTag(anime['date'].toString(), const Color(0xFF366CB6)),
                                      if ((anime['score'] ?? 0) > 0)
                                        _buildTag('★ ${anime['score']}', Colors.amber[800]!),
                                      if ((anime['rank'] ?? 0) > 0)
                                        _buildTag('排名 #${anime['rank']}', Colors.purple[700]!),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        Text(
                          '简介',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: cs.onSurface),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          anime['description']?.toString() ?? '暂无简介',
                          style: TextStyle(fontSize: 14, height: 1.6, color: cs.onSurface),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          }

          return AlertDialog(
            title: selectedItem == null ? const Text('搜索番剧评分') : null,
            content: SizedBox(
              width: double.maxFinite,
              height: 560,
              child: selectedItem == null
                  ? buildSearchResults()
                  : buildDetail(selectedItem!),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(selectedItem == null ? '关闭' : '完成'),
              ),
            ],
          );
        },
      ),
    );
    _scheduleControllerDispose([searchCtrl]);
  }

  String _resolveCoverUrl(String raw) {
    if (raw.isEmpty) return '';
    if (raw.startsWith('http')) return raw;
    if (raw.startsWith('/')) return 'https://acgntaiwan.github.io/Anime-List$raw';
    return 'https://acgntaiwan.github.io/Anime-List/$raw';
  }

  void _showAnimeDetail(Map<String, dynamic> anime) {
    String coverUrl = _resolveCoverUrl(anime['cover']?.toString() ?? '');
    final cs = Theme.of(context).colorScheme;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7, minChildSize: 0.4, maxChildSize: 0.95, expand: false,
        builder: (context, scrollController) => SingleChildScrollView(
          controller: scrollController,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 30),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 40, height: 4, decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 20),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: coverUrl.isNotEmpty
                      ? Image.network(coverUrl, width: 120, height: 170, fit: BoxFit.cover, headers: {'Referer': 'https://acgntaiwan.github.io/', 'User-Agent': 'Mozilla/5.0'}, errorBuilder: (c, e, s) => Container(width: 120, height: 170, color: cs.surfaceContainerHighest, child: const Icon(Icons.image, size: 50, color: Colors.grey)))
                      : Container(width: 120, height: 170, color: cs.surfaceContainerHighest, child: const Icon(Icons.image, size: 50, color: Colors.grey)),
                ),
                const SizedBox(width: 16),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(anime['title'] ?? '未知', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 12),
                  Wrap(spacing: 6, runSpacing: 4, children: [
                    if ((anime['premiereDate'] ?? '').toString().isNotEmpty) _buildTag(anime['premiereDate'], const Color(0xFF366CB6)),
                    if ((anime['studio'] ?? '').toString().isNotEmpty) _buildTag(anime['studio'], Colors.grey[700]!),
                    if ((anime['genre'] ?? '').toString().isNotEmpty) _buildTag(anime['genre'], Colors.orange[800]!),
                  ]),
                ])),
              ]),
              const SizedBox(height: 24),
              const Text('简介', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Text(anime['description'] ?? '暂无简介', style: TextStyle(fontSize: 14, height: 1.6, color: cs.onSurface)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: _showSearchDialog,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(12), boxShadow: [BoxShadow(color: Colors.black.withAlpha(15), blurRadius: 6)]),
            child: Row(children: [
              Icon(Icons.search, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Text('搜索番剧查看 Bangumi 评分', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14)),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Expanded(
            child: InkWell(
              onTap: _showYearQuarterPicker,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Flexible(child: Text('$_selectedYear年${_getSeasonName(_selectedQuarter)}新番', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  const Icon(Icons.arrow_drop_down, size: 28, color: Colors.grey),
                ]),
              ),
            ),
          ),
          Row(children: [
            IconButton(icon: const Icon(Icons.arrow_back_ios, size: 18), onPressed: () => _changeQuarter(false), tooltip: '上一季'),
            const Icon(Icons.local_fire_department, color: Colors.orange, size: 28),
            IconButton(icon: const Icon(Icons.arrow_forward_ios, size: 18), onPressed: () => _changeQuarter(true), tooltip: '下一季'),
          ]),
        ]),
        const SizedBox(height: 4),
        Text(_animeList.isEmpty ? '点击标题选年份季度，或直接点按钮获取' : '共 ${_animeList.length} 部作品', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: _isLoading ? null : _fetchRecommendations,
            icon: _isLoading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh),
            label: Text(_isLoading ? '加载中...' : '获取本季新番推荐'),
          ),
        ),
        const SizedBox(height: 16),
        if (_errorMessage != null)
          Container(
            padding: const EdgeInsets.all(12),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(8)),
            child: Row(children: [Icon(Icons.error_outline, color: cs.onErrorContainer), const SizedBox(width: 8), Expanded(child: Text(_errorMessage!, style: TextStyle(color: cs.onErrorContainer)))]),
          ),
        if (_animeList.isEmpty && !_isLoading && _errorMessage == null)
          const Center(child: Padding(padding: EdgeInsets.symmetric(vertical: 60), child: Column(children: [Icon(Icons.auto_awesome, size: 60, color: Colors.grey), SizedBox(height: 16), Text('点击标题选年份季度，再点按钮获取', style: TextStyle(color: Colors.grey))]))),
        ..._animeList.map((anime) => _buildAnimeCard(anime)).toList(),
      ]),
    );
  }

  Widget _buildAnimeCard(Map<String, dynamic> anime) {
    String coverUrl = _resolveCoverUrl(anime['cover']?.toString() ?? '');
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _showAnimeDetail(anime),
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 70, height: 95,
              decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
              child: coverUrl.isNotEmpty
                  ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(coverUrl, fit: BoxFit.cover, headers: {'Referer': 'https://acgntaiwan.github.io/', 'User-Agent': 'Mozilla/5.0'}, errorBuilder: (c, e, s) => const Icon(Icons.image, size: 35, color: Colors.grey)))
                  : const Icon(Icons.image, size: 35, color: Colors.grey),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(anime['title'] ?? '未知', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Wrap(spacing: 4, runSpacing: 2, children: [
                if ((anime['premiereDate'] ?? '').toString().isNotEmpty) _buildTag(anime['premiereDate'], const Color(0xFF366CB6)),
                if ((anime['studio'] ?? '').toString().isNotEmpty) _buildTag(anime['studio'], Colors.grey[700]!),
              ]),
              const SizedBox(height: 4),
              Text(anime['description'] ?? '暂无简介', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant), maxLines: 2, overflow: TextOverflow.ellipsis),
            ])),
            const Icon(Icons.chevron_right, color: Colors.grey, size: 20),
          ]),
        ),
      ),
    );
  }

  Widget _buildTag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: color.withAlpha(30), borderRadius: BorderRadius.circular(4)),
      child: Text(text, style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w500)),
    );
  }
}

// ==================== 页面二：追番记录 ====================
class AnimeRecordPage extends StatefulWidget {
  const AnimeRecordPage({super.key});
  @override
  State<AnimeRecordPage> createState() => AnimeRecordPageState();
}

class AnimeRecordPageState extends State<AnimeRecordPage> {
  List<Map<String, dynamic>> _animeList = [];
  SharedPreferences? _prefs;

  String _searchKeyword = '';
  String _categoryFilter = '全部';

  int _coverSizeIndex = 0;
  final List<double> _coverWidths = [50.0, 80.0, 120.0];
  final List<double> _coverHeights = [70.0, 115.0, 170.0];
  final List<String> _sizeNames = ['小图', '中图', '大图'];
  final List<IconData> _sizeIcons = [Icons.photo_size_select_small, Icons.photo_size_select_large, Icons.photo_size_select_actual];

  int _filterMode = 0;
  final List<String> _filterNames = ['显示全部', '想看', '观看中', '已看完', '弃番'];
  final List<IconData> _filterIcons = [Icons.filter_list, Icons.bookmark_border, Icons.play_circle_outline, Icons.check_circle, Icons.cancel_outlined];

  static const List<String> _watchStatuses = ['想看', '观看中', '已看完', '弃番'];

  Color _statusColor(String status) {
    switch (status) {
      case '观看中': return Colors.blue;
      case '已看完': return Colors.green;
      case '弃番': return Colors.grey;
      default: return Colors.orange;
    }
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case '观看中': return Icons.play_circle_outline;
      case '已看完': return Icons.check_circle_outline;
      case '弃番': return Icons.cancel_outlined;
      default: return Icons.bookmark_border;
    }
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _prefs = prefs;
    final jsonString = prefs.getString('animeList');
    if (jsonString != null && jsonString.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(jsonString);
        if (decoded is List) {
          final loaded = <Map<String, dynamic>>[];
          for (final e in decoded) {
            if (e is Map) {
              final map = Map<String, dynamic>.from(e);
              map['sessions'] = map['sessions'] is List ? map['sessions'] : <dynamic>[];
              map['isFinished'] = map['isFinished'] == true;
              final legacyStatus = map['status']?.toString();
              map['status'] = _watchStatuses.contains(legacyStatus) ? legacyStatus! : (map['isFinished'] == true ? '已看完' : '想看');
              if (map['status'] == '已看完') map['isFinished'] = true;
              if (map['status'] != '已看完') map['isFinished'] = false;
              map['category'] = map['category']?.toString() ?? '番剧';
              map['isFavorite'] = map['isFavorite'] == true;
              map['volumes'] = map['volumes'] is List ? [for (int i = 0; i < map['volumes'].length; i++) _normalizeVolume(map['volumes'][i], i)] : <Map<String, dynamic>>[];
              map['title'] = map['title']?.toString() ?? '';
              map['subtitle'] = map['subtitle']?.toString() ?? (map['category'] == '番剧' ? '0集 00:00:00' : '未开始');
              loaded.add(map);
            }
          }
          setState(() => _animeList = loaded);
          return;
        }
      } catch (e) {
        debugPrint('读取 animeList 失败: $e');
      }
    }
    setState(() {
      _animeList = [
        {
          'title': '长按可以删除',
          'subtitle': '0集 00:00:00',
          'cover': '',
          'isFinished': false,
          'status': '想看',
          'category': '番剧',
          'volumes': [],
          'sessions': [{'start': '2008-11-29', 'end': '2008-11-29'}],
        },
      ];
    });
    await _saveData();
  }

  Future<void> _saveData() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setString('animeList', jsonEncode(_animeList));
  }

  String _sortMode = 'none';

  static const Map<String, String> _sortLabels = {
    'startAsc': '观看时间正序',
    'startDesc': '观看时间倒序',
    'endAsc': '结束时间正序',
    'endDesc': '结束时间倒序',
  };

  void setSortMode(String mode) {
    setState(() => _sortMode = mode);
    final label = _sortLabels[mode];
    if (label != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已按$label排序'), duration: const Duration(milliseconds: 800)),
      );
    }
  }

  /// 一条记录可能有多段观看记录：观看时间取最早的一段，结束时间取最晚的一段。
  DateTime? _firstStart(Map<String, dynamic> anime) {
    DateTime? best;
    for (final session in (anime['sessions'] as List?) ?? const <dynamic>[]) {
      if (session is! Map) continue;
      final value = DateTime.tryParse(session['start']?.toString() ?? '');
      if (value == null) continue;
      if (best == null || value.isBefore(best)) best = value;
    }
    return best;
  }

  DateTime? _lastEnd(Map<String, dynamic> anime) {
    DateTime? best;
    for (final session in (anime['sessions'] as List?) ?? const <dynamic>[]) {
      if (session is! Map) continue;
      final value = DateTime.tryParse(session['end']?.toString() ?? '');
      if (value == null) continue;
      if (best == null || value.isAfter(best)) best = value;
    }
    return best;
  }

  /// 没有日期的记录不分正序倒序，一律排在最后。
  int _compareDate(DateTime? a, DateTime? b, {required bool ascending}) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return ascending ? a.compareTo(b) : b.compareTo(a);
  }

  int _compareBySortMode(Map<String, dynamic> a, Map<String, dynamic> b) {
    switch (_sortMode) {
      case 'startAsc':
        return _compareDate(_firstStart(a), _firstStart(b), ascending: true);
      case 'startDesc':
        return _compareDate(_firstStart(a), _firstStart(b), ascending: false);
      case 'endAsc':
        return _compareDate(_lastEnd(a), _lastEnd(b), ascending: true);
      case 'endDesc':
        return _compareDate(_lastEnd(a), _lastEnd(b), ascending: false);
      default:
        return 0;
    }
  }

  /// 收藏置顶 + 当前排序。List.sort 不稳定，所以用原始下标兜底，保证同键记录顺序不乱跳。
  List<Map<String, dynamic>> _orderForDisplay(List<Map<String, dynamic>> source) {
    final entries = <({int index, Map<String, dynamic> anime})>[
      for (var i = 0; i < source.length; i++) (index: i, anime: source[i]),
    ];
    entries.sort((a, b) {
      final favoriteA = a.anime['isFavorite'] == true;
      final favoriteB = b.anime['isFavorite'] == true;
      if (favoriteA != favoriteB) return favoriteA ? -1 : 1;
      final byMode = _compareBySortMode(a.anime, b.anime);
      if (byMode != 0) return byMode;
      return a.index.compareTo(b.index);
    });
    return [for (final entry in entries) entry.anime];
  }

  Future<void> _showAnimeSearchDialog({
    required TextEditingController titleController,
    required TextEditingController coverController,
    required TextEditingController descController,
    required StateSetter setStateDialog,
    required String category,
  }) async {
    final TextEditingController searchCtrl = TextEditingController(text: titleController.text);
    List<Map<String, dynamic>> results = [];
    bool isSearching = false;
    String? searchError;
    final int searchType = category == '番剧' ? 2 : 1;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateSearch) {
          Future<void> doSearch() async {
            if (searchCtrl.text.trim().isEmpty) return;
            setStateSearch(() { isSearching = true; searchError = null; results = []; });
            final r = await searchBangumi(searchCtrl.text.trim(), type: searchType);
            if (!context.mounted) return;
            setStateSearch(() { results = r; isSearching = false; });
            if (r.isEmpty) setStateSearch(() { searchError = '没找到相关内容'; });
          }

          return AlertDialog(
            title: Text('搜索$category'),
            content: SizedBox(
              width: double.maxFinite, height: 450,
              child: Column(children: [
                Row(children: [
                  Expanded(child: TextField(controller: searchCtrl, decoration: const InputDecoration(hintText: '输入名字', border: OutlineInputBorder()), onSubmitted: (_) => doSearch())),
                  const SizedBox(width: 8),
                  ElevatedButton(onPressed: isSearching ? null : doSearch, child: isSearching ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('搜索')),
                ]),
                const SizedBox(height: 12),
                if (searchError != null) Text(searchError!, style: const TextStyle(color: Colors.red)),
                Expanded(
                  child: results.isEmpty
                      ? Center(child: Text(isSearching ? '搜索中...' : '输入名字后点搜索', style: const TextStyle(color: Colors.grey)))
                      : ListView.builder(
                          itemCount: results.length,
                          itemBuilder: (context, index) {
                            final item = results[index];
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: ListTile(
                                leading: item['cover'].toString().isNotEmpty
                                    ? ClipRRect(borderRadius: BorderRadius.circular(4), child: Image.network(item['cover'], width: 45, height: 60, fit: BoxFit.cover, headers: {'Referer': 'https://bgm.tv/', 'User-Agent': 'Mozilla/5.0'}, errorBuilder: (c, e, s) => const Icon(Icons.image, size: 30, color: Colors.grey)))
                                    : const Icon(Icons.image, size: 30, color: Colors.grey),
                                title: Text(item['title'], maxLines: 2, overflow: TextOverflow.ellipsis),
                                subtitle: Text('${item['date']}   ★ ${item['score']}', style: const TextStyle(fontSize: 12)),
                                onTap: () {
                                  setStateDialog(() {
                                    titleController.text = item['title'];
                                    if (item['cover'].toString().isNotEmpty) coverController.text = item['cover'];
                                    if (item['description'].toString().isNotEmpty) descController.text = item['description'];
                                  });
                                  Navigator.pop(context);
                                  messenger.showSnackBar(SnackBar(content: Text('已导入《${item['title']}》'), duration: const Duration(milliseconds: 800)));
                                },
                              ),
                            );
                          },
                        ),
                ),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
          );
        },
      ),
    );
    _scheduleControllerDispose([searchCtrl]);
  }

  Future<String?> _showAnimeProgressPicker(BuildContext context, String currentProgress, {String title = ''}) async {
    int episode = 0, hour = 0, minute = 0, second = 0;
    final epMatch = RegExp(r'(\d+)\s*集').firstMatch(currentProgress);
    if (epMatch != null) episode = int.tryParse(epMatch.group(1)!) ?? 0;
    final timeMatch = RegExp(r'(\d+):(\d+):(\d+)').firstMatch(currentProgress);
    if (timeMatch != null) {
      hour = int.tryParse(timeMatch.group(1)!) ?? 0;
      minute = int.tryParse(timeMatch.group(2)!) ?? 0;
      second = int.tryParse(timeMatch.group(3)!) ?? 0;
    }

    final epCtrl = TextEditingController(text: episode > 0 ? episode.toString() : '');
    final hCtrl = TextEditingController(text: hour.toString().padLeft(2, '0'));
    final mCtrl = TextEditingController(text: minute.toString().padLeft(2, '0'));
    final sCtrl = TextEditingController(text: second.toString().padLeft(2, '0'));
    final durationCtrl = TextEditingController();
    bool addHistory = false;
    DateTime historyDate = DateTime.now();

    String dateText(DateTime date) =>
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setStateDialog) => AlertDialog(
          title: const Text('设置观看进度'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Expanded(child: TextField(
                  controller: epCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '集数', border: OutlineInputBorder()),
                )),
                const SizedBox(width: 8),
                const Text('集', style: TextStyle(fontSize: 16)),
              ]),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: TextField(controller: hCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '时', border: OutlineInputBorder()))),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text(':', style: TextStyle(fontSize: 20))),
                Expanded(child: TextField(controller: mCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '分', border: OutlineInputBorder()))),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 6), child: Text(':', style: TextStyle(fontSize: 20))),
                Expanded(child: TextField(controller: sCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '秒', border: OutlineInputBorder()))),
              ]),
              const Divider(height: 28),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: addHistory,
                onChanged: (value) => setStateDialog(() => addHistory = value ?? false),
                title: const Text('同步到每日观看历史'),
                subtitle: const Text('本次修改的观看行为会同时添加到历史记录和热力图'),
                controlAffinity: ListTileControlAffinity.leading,
              ),
              if (addHistory) ...[
                const SizedBox(height: 4),
                Row(children: [
                  const Text('观看日期：'),
                  TextButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: dialogContext,
                        initialDate: historyDate,
                        firstDate: DateTime(2020),
                        lastDate: DateTime.now(),
                      );
                      if (picked != null) setStateDialog(() => historyDate = picked);
                    },
                    icon: const Icon(Icons.calendar_today, size: 17),
                    label: Text(dateText(historyDate)),
                  ),
                ]),
                TextField(
                  controller: durationCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '观看时长（分钟）',
                    hintText: '例如 24',
                    border: OutlineInputBorder(),
                    suffixText: '分钟',
                  ),
                ),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('取消')),
            TextButton(onPressed: () async {
              final ep = epCtrl.text.trim();
              final h = (int.tryParse(hCtrl.text.trim()) ?? 0).toString().padLeft(2, '0');
              final m = (int.tryParse(mCtrl.text.trim()) ?? 0).toString().padLeft(2, '0');
              final sec = (int.tryParse(sCtrl.text.trim()) ?? 0).toString().padLeft(2, '0');

              if (addHistory) {
                final duration = int.tryParse(durationCtrl.text.trim());
                if (duration == null || duration <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写有效的观看时长')));
                  return;
                }

                final prefs = _prefs ?? await SharedPreferences.getInstance();
                _prefs = prefs;
                List<Map<String, dynamic>> logs = [];
                final raw = prefs.getString('dailyLogs');
                if (raw != null && raw.trim().isNotEmpty) {
                  try {
                    final decoded = jsonDecode(raw);
                    if (decoded is List) {
                      logs = decoded.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
                    }
                  } catch (e) {
                    debugPrint('读取 dailyLogs 失败: $e');
                  }
                }

                final historyTitle = title.trim().isNotEmpty ? title.trim() : '未知番剧';
                logs.add({
                  'date': dateText(historyDate),
                  'title': historyTitle,
                  'duration': duration,
                  'episode': int.tryParse(ep) ?? 0,
                });
                logs.sort((a, b) => (b['date']?.toString() ?? '').compareTo(a['date']?.toString() ?? ''));
                await prefs.setString('dailyLogs', jsonEncode(logs));
              }

              if (!dialogContext.mounted) return;
              Navigator.pop(dialogContext, '${ep.isNotEmpty ? ep : "0"}集 $h:$m:$sec');
            }, child: const Text('确定')),
          ],
        ),
      ),
    );
    _scheduleControllerDispose([epCtrl, hCtrl, mCtrl, sCtrl, durationCtrl]);
    return result;
  }

  Future<String?> _showNovelProgressPicker(BuildContext context, String currentProgress) async {
    String volume = '';
    String chapter = '';
    final volMatch = RegExp(r'第\s*([\d一二三四五六七八九十百.]+)\s*卷').firstMatch(currentProgress);
    if (volMatch != null) volume = volMatch.group(1) ?? '';
    final chapMatch = RegExp(r'第\s*([\d一二三四五六七八九十百.]+)\s*话').firstMatch(currentProgress);
    if (chapMatch != null) chapter = chapMatch.group(1) ?? '';

    final volCtrl = TextEditingController(text: volume);
    final chapCtrl = TextEditingController(text: chapter);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('设置阅读进度'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(child: TextField(controller: volCtrl, decoration: const InputDecoration(labelText: '卷 (可留空)', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            const Text('卷', style: TextStyle(fontSize: 16)),
          ]),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: TextField(controller: chapCtrl, decoration: const InputDecoration(labelText: '话', border: OutlineInputBorder()))),
            const SizedBox(width: 8),
            const Text('话', style: TextStyle(fontSize: 16)),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(onPressed: () {
            final v = volCtrl.text.trim();
            final c = chapCtrl.text.trim();
            final parts = <String>[];
            if (v.isNotEmpty) parts.add('第$v卷');
            if (c.isNotEmpty) parts.add('第$c话');
            Navigator.pop(context, parts.isEmpty ? '未开始' : parts.join(' '));
          }, child: const Text('确定')),
        ],
      ),
    );
    _scheduleControllerDispose([volCtrl, chapCtrl]);
    return result;
  }

  static const List<String> _volumeStatuses = ['未开始', '阅读中', '已读', '弃读'];

  Map<String, dynamic> _normalizeVolume(dynamic raw, int index) {
    final v = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final status = _volumeStatuses.contains(v['status']?.toString())
        ? v['status'].toString()
        : ((v['progress']?.toString().trim().isNotEmpty ?? false) ? '阅读中' : '未开始');
    return {
      'name': (v['name']?.toString().trim().isNotEmpty ?? false) ? v['name'].toString().trim() : '第${index + 1}卷',
      'progress': v['progress']?.toString() ?? '',
      'status': status,
      'cover': v['cover']?.toString() ?? '',
      'note': v['note']?.toString() ?? '',
      'sessions': _normalizeSessions(v['sessions']),
    };
  }

  // 分册管理改为独立页面：页面内部自己维护状态，完成后一次性把结果返回给记录编辑页。
  Future<void> _showVolumeManager({
    required List<Map<String, dynamic>> volumes,
    required StateSetter setStateDialog,
  }) async {
    final result = await Navigator.of(context).push<List<Map<String, dynamic>>>(
      PageRouteBuilder<List<Map<String, dynamic>>>(
        pageBuilder: (_, __, ___) => VolumeManagerPage(
          volumes: [
            for (int i = 0; i < volumes.length; i++)
              _normalizeVolume(volumes[i], i),
          ],
        ),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        transitionsBuilder: (_, __, ___, child) => child,
      ),
    );

    // 独立页面已经完全退出后，才更新外层编辑弹窗的数据。
    if (result != null && mounted) {
      volumes
        ..clear()
        ..addAll([
          for (int i = 0; i < result.length; i++)
            _normalizeVolume(result[i], i),
        ]);
      setStateDialog(() {});
    }
  }

  Widget _buildDatePickerField({required BuildContext context, required String label, required TextEditingController controller, required StateSetter setStateDialog}) {
    return Expanded(
      child: InkWell(
        onTap: () async {
          DateTime initialDate = DateTime.now();
          if (controller.text.isNotEmpty) { try { initialDate = DateTime.parse(controller.text); } catch (_) {} }
          final DateTime? picked = await showDatePicker(context: context, initialDate: initialDate, firstDate: DateTime(1900), lastDate: DateTime.now().add(const Duration(days: 365)));
          if (picked != null) {
            setStateDialog(() { controller.text = '${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}'; });
          }
        },
        child: InputDecorator(
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), suffixIcon: const Icon(Icons.calendar_today, size: 18)),
          child: Text(
            controller.text.isEmpty ? '请选择日期' : controller.text,
            style: TextStyle(
              color: controller.text.isEmpty
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : Theme.of(context).colorScheme.onSurface,
              fontSize: 15,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategorySelector(String current, ValueChanged<String> onChanged) {
    return Wrap(
      spacing: 8,
      children: ['番剧', '小说', '漫画'].map((cat) {
        return ChoiceChip(
          label: Text(cat),
          selected: current == cat,
          onSelected: (_) => onChanged(cat),
          selectedColor: const Color(0xFF366CB6),
          labelStyle: TextStyle(
            color: current == cat
                ? Colors.white
                : Theme.of(context).colorScheme.onSurface,
          ),
        );
      }).toList(),
    );
  }

  Widget _buildStatusSelector({required String value, required ValueChanged<String> onChanged}) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      decoration: const InputDecoration(labelText: '观看状态', border: OutlineInputBorder()),
      items: _watchStatuses
          .map((s) => DropdownMenuItem(
                value: s,
                child: Row(children: [
                  Icon(_statusIcon(s), size: 20, color: _statusColor(s)),
                  const SizedBox(width: 8),
                  Text(s),
                ]),
              ))
          .toList(),
      onChanged: (val) {
        if (val != null) onChanged(val);
      },
    );
  }

  Widget _buildFavoriteTile({required bool value, required ValueChanged<bool> onChanged}) {
    return CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: value,
      onChanged: (checked) => onChanged(checked ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      secondary: Icon(
        value ? Icons.star : Icons.star_border,
        color: value ? Colors.amber[700] : Colors.grey,
      ),
      title: const Text('收藏', style: TextStyle(fontSize: 14)),
      subtitle: const Text('收藏的条目会在记录页置顶显示', style: TextStyle(fontSize: 12)),
    );
  }

  Future<void> _addAnime() async {
    final TextEditingController titleController = TextEditingController();
    final TextEditingController subtitleController = TextEditingController(text: '0集 00:00:00');
    final TextEditingController coverController = TextEditingController();
    final TextEditingController descController = TextEditingController();
    String status = '想看';
    bool isFavorite = false;
    String category = '番剧';
    List<Map<String, dynamic>> volumes = [];
    List<Map<String, TextEditingController>> sessions = [{'start': TextEditingController(), 'end': TextEditingController()}];

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            title: const Text('添加'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('分类：', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                _buildCategorySelector(category, (val) {
                  setStateDialog(() {
                    category = val;
                    if (val == '番剧') subtitleController.text = '0集 00:00:00';
                    else subtitleController.text = '未开始';
                  });
                }),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: TextField(controller: titleController, decoration: const InputDecoration(labelText: '名字', hintText: '例如：海贼王'))),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.search, color: Color(0xFF366CB6)),
                    tooltip: '搜索',
                    onPressed: () {
                      _showAnimeSearchDialog(
                        titleController: titleController,
                        coverController: coverController,
                        descController: descController,
                        setStateDialog: setStateDialog,
                        category: category,
                      );
                    },
                  ),
                ]),
                const SizedBox(height: 12),
                _buildStatusSelector(value: status, onChanged: (val) => setStateDialog(() => status = val)),
                const SizedBox(height: 4),
                _buildFavoriteTile(value: isFavorite, onChanged: (val) => setStateDialog(() => isFavorite = val)),
                const SizedBox(height: 4),
                if (category == '番剧')
                  InkWell(
                    onTap: () async {
                      final result = await _showAnimeProgressPicker(context, subtitleController.text, title: titleController.text);
                      if (result != null) { subtitleController.text = result; setStateDialog(() {}); }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: '当前进度', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit)),
                      child: Text(subtitleController.text, style: const TextStyle(fontSize: 16)),
                    ),
                  )
                else ...[
                  Row(children: [
                    Expanded(child: Text('分册：${volumes.length} 卷', style: const TextStyle(fontSize: 14))),
                    TextButton.icon(
                      onPressed: () => _showVolumeManager(volumes: volumes, setStateDialog: setStateDialog),
                      icon: const Icon(Icons.menu_book, size: 18),
                      label: const Text('管理分册'),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: () async {
                      final result = await _showNovelProgressPicker(context, subtitleController.text);
                      if (result != null) { subtitleController.text = result; setStateDialog(() {}); }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: '总进度', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit)),
                      child: Text(subtitleController.text, style: const TextStyle(fontSize: 16)),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                if (coverController.text.isNotEmpty)
                  Center(child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.network(coverController.text, width: 80, height: 110, fit: BoxFit.cover, headers: {'Referer': 'https://bgm.tv/', 'User-Agent': 'Mozilla/5.0'}, errorBuilder: (c, e, s) => const Icon(Icons.image, size: 40, color: Colors.grey)))),
                if (descController.text.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(descController.text, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant), maxLines: 3, overflow: TextOverflow.ellipsis)),
                const SizedBox(height: 8),
                Center(child: TextButton.icon(onPressed: () async {
                  final ImagePicker picker = ImagePicker();
                  final XFile? image = await picker.pickImage(source: ImageSource.gallery);
                  if (image != null) { setStateDialog(() { coverController.text = image.path; }); }
                }, icon: const Icon(Icons.photo_library), label: const Text('从相册选择封面'))),
                const Divider(),
                const Text('观看时间记录 (可多段):', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ...sessions.asMap().entries.map((entry) {
                  int idx = entry.key;
                  var controllers = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: Row(children: [
                      _buildDatePickerField(context: context, label: '开始日期', controller: controllers['start']!, setStateDialog: setStateDialog),
                      const SizedBox(width: 8),
                      _buildDatePickerField(context: context, label: '结束日期', controller: controllers['end']!, setStateDialog: setStateDialog),
                      IconButton(icon: const Icon(Icons.remove_circle, color: Colors.red), onPressed: () { setStateDialog(() { final removed = sessions.removeAt(idx); removed['start']?.dispose(); removed['end']?.dispose(); }); }),
                    ]),
                  );
                }).toList(),
                TextButton.icon(onPressed: () { setStateDialog(() { sessions.add({'start': TextEditingController(), 'end': TextEditingController()}); }); }, icon: const Icon(Icons.add), label: const Text('添加观看记录')),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
              TextButton(onPressed: () {
                if (titleController.text.isNotEmpty) {
                  List<Map<String, String>> sessionData = [];
                  for (var ctrl in sessions) {
                    if (ctrl['start']!.text.isNotEmpty || ctrl['end']!.text.isNotEmpty) {
                      sessionData.add({'start': ctrl['start']!.text.trim(), 'end': ctrl['end']!.text.trim()});
                    }
                  }
                  setState(() {
                    _animeList.add({
                      'title': titleController.text,
                      'subtitle': subtitleController.text,
                      'cover': coverController.text,
                      'description': descController.text,
                      'isFinished': status == '已看完',
                      'status': status,
                      'isFavorite': isFavorite,
                      'category': category,
                      'volumes': [for (int i = 0; i < volumes.length; i++) _normalizeVolume(volumes[i], i)],
                      'sessions': sessionData,
                    });
                  });
                  _saveData();
                }
                Navigator.pop(context);
              }, child: const Text('添加')),
            ],
          );
        },
      ),
    );
    _scheduleControllerDispose([
      titleController,
      subtitleController,
      coverController,
      descController,
      for (final session in sessions) ...[session['start'], session['end']],
    ]);
  }

  Future<void> _editAnime(int index) async {
    final titleController = TextEditingController(text: _animeList[index]['title']);
    final subtitleController = TextEditingController(text: _animeList[index]['subtitle']);
    final coverController = TextEditingController(text: _animeList[index]['cover'] ?? '');
    final descController = TextEditingController(text: _animeList[index]['description'] ?? '');
    String status = _watchStatuses.contains(_animeList[index]['status']?.toString())
        ? _animeList[index]['status'].toString()
        : ((_animeList[index]['isFinished'] ?? false) ? '已看完' : '想看');
    bool isFavorite = _animeList[index]['isFavorite'] == true;
    String category = _animeList[index]['category'] ?? '番剧';
    List<Map<String, dynamic>> volumes = (_animeList[index]['volumes'] is List)
        ? [for (int i = 0; i < (_animeList[index]['volumes'] as List).length; i++) _normalizeVolume((_animeList[index]['volumes'] as List)[i], i)]
        : <Map<String, dynamic>>[];

    List<dynamic> existingSessions = _animeList[index]['sessions'] ?? [];
    List<Map<String, TextEditingController>> sessions = existingSessions.map((e) => {'start': TextEditingController(text: e['start'] ?? ''), 'end': TextEditingController(text: e['end'] ?? '')}).toList();
    if (sessions.isEmpty) sessions.add({'start': TextEditingController(), 'end': TextEditingController()});

    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return AlertDialog(
            title: const Text('编辑'),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('分类：', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                const SizedBox(height: 6),
                _buildCategorySelector(category, (val) => setStateDialog(() {
                    if (category == val) return;
                    category = val;
                    subtitleController.text = val == '番剧' ? '0集 00:00:00' : '未开始';
                    if (val == '番剧') volumes = [];
                  })),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(child: TextField(controller: titleController, decoration: const InputDecoration(labelText: '名字'))),
                  const SizedBox(width: 8),
                  IconButton(icon: const Icon(Icons.search, color: Color(0xFF366CB6)), onPressed: () {
                    _showAnimeSearchDialog(
                      titleController: titleController,
                      coverController: coverController,
                      descController: descController,
                      setStateDialog: setStateDialog,
                      category: category,
                    );
                  }),
                ]),
                const SizedBox(height: 12),
                _buildStatusSelector(value: status, onChanged: (val) => setStateDialog(() => status = val)),
                const SizedBox(height: 4),
                _buildFavoriteTile(value: isFavorite, onChanged: (val) => setStateDialog(() => isFavorite = val)),
                const SizedBox(height: 4),
                if (category == '番剧')
                  InkWell(
                    onTap: () async {
                      final result = await _showAnimeProgressPicker(context, subtitleController.text, title: titleController.text);
                      if (result != null) { subtitleController.text = result; setStateDialog(() {}); }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: '当前进度', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit)),
                      child: Text(subtitleController.text, style: const TextStyle(fontSize: 16)),
                    ),
                  )
                else ...[
                  Row(children: [
                    Expanded(child: Text('分册：${volumes.length} 卷', style: const TextStyle(fontSize: 14))),
                    TextButton.icon(
                      onPressed: () => _showVolumeManager(volumes: volumes, setStateDialog: setStateDialog),
                      icon: const Icon(Icons.menu_book, size: 18),
                      label: const Text('管理分册'),
                    ),
                  ]),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: () async {
                      final result = await _showNovelProgressPicker(context, subtitleController.text);
                      if (result != null) { subtitleController.text = result; setStateDialog(() {}); }
                    },
                    child: InputDecorator(
                      decoration: const InputDecoration(labelText: '总进度', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit)),
                      child: Text(subtitleController.text, style: const TextStyle(fontSize: 16)),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                if (coverController.text.isNotEmpty)
                  Center(child: ClipRRect(borderRadius: BorderRadius.circular(6), child: coverController.text.startsWith('http') ? Image.network(coverController.text, width: 80, height: 110, fit: BoxFit.cover, headers: {'Referer': 'https://bgm.tv/', 'User-Agent': 'Mozilla/5.0'}, errorBuilder: (c, e, s) => const Icon(Icons.image, size: 40, color: Colors.grey)) : Image.file(File(coverController.text), width: 80, height: 110, fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.image, size: 40, color: Colors.grey)))),
                if (descController.text.isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 8), child: Text(descController.text, style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant), maxLines: 3, overflow: TextOverflow.ellipsis)),
                Center(child: TextButton.icon(onPressed: () async {
                  final ImagePicker picker = ImagePicker();
                  final XFile? image = await picker.pickImage(source: ImageSource.gallery);
                  if (image != null) { setStateDialog(() { coverController.text = image.path; }); }
                }, icon: const Icon(Icons.photo_library), label: const Text('更换封面'))),
                const Divider(),
                const Text('观看时间记录 (可多段):', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                ...sessions.asMap().entries.map((entry) {
                  int idx = entry.key;
                  var controllers = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: Row(children: [
                      _buildDatePickerField(context: context, label: '开始日期', controller: controllers['start']!, setStateDialog: setStateDialog),
                      const SizedBox(width: 8),
                      _buildDatePickerField(context: context, label: '结束日期', controller: controllers['end']!, setStateDialog: setStateDialog),
                      IconButton(icon: const Icon(Icons.remove_circle, color: Colors.red), onPressed: () { setStateDialog(() { final removed = sessions.removeAt(idx); removed['start']?.dispose(); removed['end']?.dispose(); }); }),
                    ]),
                  );
                }).toList(),
                TextButton.icon(onPressed: () { setStateDialog(() { sessions.add({'start': TextEditingController(), 'end': TextEditingController()}); }); }, icon: const Icon(Icons.add), label: const Text('添加观看记录')),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
              TextButton(onPressed: () {
                if (titleController.text.isNotEmpty) {
                  List<Map<String, String>> sessionData = [];
                  for (var ctrl in sessions) {
                    if (ctrl['start']!.text.isNotEmpty || ctrl['end']!.text.isNotEmpty) {
                      sessionData.add({'start': ctrl['start']!.text.trim(), 'end': ctrl['end']!.text.trim()});
                    }
                  }
                  setState(() {
                    _animeList[index]['title'] = titleController.text;
                    _animeList[index]['subtitle'] = subtitleController.text;
                    _animeList[index]['cover'] = coverController.text;
                    _animeList[index]['description'] = descController.text;
                    _animeList[index]['isFinished'] = status == '已看完';
                    _animeList[index]['status'] = status;
                    _animeList[index]['isFavorite'] = isFavorite;
                    _animeList[index]['category'] = category;
                    _animeList[index]['volumes'] = [for (int i = 0; i < volumes.length; i++) _normalizeVolume(volumes[i], i)];
                    _animeList[index]['sessions'] = sessionData;
                  });
                  _saveData();
                }
                Navigator.pop(context);
              }, child: const Text('保存')),
            ],
          );
        },
      ),
    );
    _scheduleControllerDispose([
      titleController,
      subtitleController,
      coverController,
      descController,
      for (final session in sessions) ...[session['start'], session['end']],
    ]);
  }

  void _deleteAnime(int index) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除'),
        content: Text('确定要删除《${_animeList[index]['title']}》吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(onPressed: () { setState(() => _animeList.removeAt(index)); _saveData(); Navigator.pop(context); }, child: const Text('删除', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = _animeList.where((anime) {
      if (_categoryFilter != '全部' && anime['category'] != _categoryFilter) return false;
      if (_searchKeyword.isNotEmpty) {
        String title = anime['title'].toString().toLowerCase();
        String subtitle = anime['subtitle'].toString().toLowerCase();
        if (!title.contains(_searchKeyword.toLowerCase()) && !subtitle.contains(_searchKeyword.toLowerCase())) return false;
      }
      final status = _watchStatuses.contains(anime['status']?.toString())
          ? anime['status'].toString()
          : ((anime['isFinished'] ?? false) ? '已看完' : '想看');
      if (_filterMode > 0) return status == _filterNames[_filterMode];
      return true;
    }).toList();
    // 收藏项永远置顶，其余按当前排序方式排列。
    final List<Map<String, dynamic>> displayList = _orderForDisplay(filtered);

    return Scaffold(
      body: Stack(
        children: [
          ListView.builder(
            padding: const EdgeInsets.only(top: 190, bottom: 150),
            itemCount: displayList.length,
            itemBuilder: (context, index) {
              final anime = displayList[index];
              final originalIndex = _animeList.indexOf(anime);
              final isFav = anime['isFavorite'] == true;
              String coverUrl = anime['cover'] ?? '';
              List<dynamic> volumes = anime['volumes'] ?? [];
              List<dynamic> sessions = anime['sessions'] ?? [];
              String sessionSummary = '';
              if (sessions.isNotEmpty) {
                sessionSummary = '观看记录 (${sessions.length} 段): ';
                for (var s in sessions) {
                  sessionSummary += '${s['start']}~${s['end']}  ';
                }
              }

              return InkWell(
                onTap: () => _editAnime(originalIndex),
                onLongPress: () => _deleteAnime(originalIndex),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    SizedBox(
                      width: _coverWidths[_coverSizeIndex],
                      height: _coverHeights[_coverSizeIndex],
                      child: coverUrl.isNotEmpty
                          ? ClipRRect(borderRadius: BorderRadius.circular(8), child: coverUrl.startsWith('http') ? Image.network(coverUrl, fit: BoxFit.cover, headers: {'Referer': 'https://bgm.tv/', 'User-Agent': 'Mozilla/5.0'}, errorBuilder: (c, e, s) => const Icon(Icons.movie_outlined, color: Colors.grey)) : Image.file(File(coverUrl), fit: BoxFit.cover, errorBuilder: (c, e, s) => const Icon(Icons.movie_outlined, color: Colors.grey)))
                          : Container(decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.movie_outlined, color: Colors.grey)),
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const SizedBox(height: 4),
                      Row(children: [
                        if (anime['category'] != null && anime['category'] != '番剧')
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(color: Colors.purple.withAlpha(30), borderRadius: BorderRadius.circular(4)),
                            child: Text(anime['category'], style: TextStyle(fontSize: 10, color: Colors.purple[700], fontWeight: FontWeight.bold)),
                          ),
                        Expanded(child: Text(anime['title'], style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ]),
                      const SizedBox(height: 8),
                      Builder(builder: (context) {
                        final status = _watchStatuses.contains(anime['status']?.toString())
                            ? anime['status'].toString()
                            : ((anime['isFinished'] ?? false) ? '已看完' : '想看');
                        final color = _statusColor(status);
                        return Row(children: [
                          Icon(_statusIcon(status), size: 17, color: color),
                          const SizedBox(width: 4),
                          Text(status, style: TextStyle(fontSize: 14, color: color, fontWeight: FontWeight.w600)),
                          if (status != '已看完') ...[
                            const SizedBox(width: 10),
                            Expanded(child: Text(anime['subtitle'], style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis)),
                          ],
                        ]);
                      }),
                      if (volumes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text('共 ${volumes.length} 卷', style: TextStyle(fontSize: 12, color: Colors.purple[400])),
                      ],
                      if (sessionSummary.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(sessionSummary, style: TextStyle(fontSize: 12, color: Colors.blue[400])),
                      ],
                    if ((anime['category'] == '小说' || anime['category'] == '漫画') && volumes.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '分册：${volumes.where((v) => v is Map && v['status'] == '已读').length}/${volumes.length} 已读'
                        '${volumes.any((v) => v is Map && v['status'] == '阅读中') ? ' · ${volumes.firstWhere((v) => v is Map && v['status'] == '阅读中')['name']} 阅读中' : ''}',
                        style: TextStyle(fontSize: 12, color: Colors.indigo[400]),
                      ),
                    ],
                    ])),
                    IconButton(
                      tooltip: isFav ? '取消收藏' : '收藏（置顶）',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        isFav ? Icons.star : Icons.star_border,
                        color: isFav ? Colors.amber[700] : Colors.grey,
                      ),
                      onPressed: () {
                        setState(() => _animeList[originalIndex]['isFavorite'] = !isFav);
                        _saveData();
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(isFav ? '已取消收藏' : '已收藏'),
                          duration: const Duration(milliseconds: 800),
                        ));
                      },
                    ),
                    PopupMenuButton<String>(
                      tooltip: '修改观看状态',
                      icon: const Icon(Icons.more_vert, color: Colors.grey),
                      onSelected: (value) {
                        setState(() {
                          _animeList[originalIndex]['status'] = value;
                          _animeList[originalIndex]['isFinished'] = value == '已看完';
                        });
                        _saveData();
                      },
                      itemBuilder: (context) => _watchStatuses.map((s) => PopupMenuItem<String>(
                        value: s,
                        child: Row(children: [Icon(_statusIcon(s), size: 20, color: _statusColor(s)), const SizedBox(width: 8), Text(s)]),
                      )).toList(),
                    ),
                  ]),
                ),
              );
            },
          ),
          Positioned(
            top: 16, left: 16, right: 16,
            child: Column(children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: ['全部', '番剧', '小说', '漫画'].map((cat) {
                  bool selected = _categoryFilter == cat;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(cat),
                      selected: selected,
                      onSelected: (_) => setState(() => _categoryFilter = cat),
                      selectedColor: const Color(0xFF366CB6),
                      labelStyle: TextStyle(
                        color: selected ? Colors.white : cs.onSurface,
                        fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                  );
                }).toList()),
              ),
              const SizedBox(height: 8),
              TextField(
                onChanged: (value) => setState(() => _searchKeyword = value),
                decoration: InputDecoration(
                  hintText: '搜索番剧名字或进度',
                  prefixIcon: const Icon(Icons.search),
                  filled: true, fillColor: cs.surface,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.symmetric(vertical: 0),
                ),
              ),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Card(
                  elevation: 4, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)), color: cs.surface,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () {
                      setState(() => _coverSizeIndex = (_coverSizeIndex + 1) % _coverWidths.length);
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已切换为：${_sizeNames[_coverSizeIndex]}'), duration: const Duration(milliseconds: 800), behavior: SnackBarBehavior.floating, width: 150));
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(_sizeIcons[_coverSizeIndex], color: const Color(0xFF366CB6)),
                        const SizedBox(width: 6),
                        Text(_sizeNames[_coverSizeIndex], style: const TextStyle(color: Color(0xFF366CB6), fontWeight: FontWeight.bold)),
                      ]),
                    ),
                  ),
                ),
                FloatingActionButton.small(
                  heroTag: 'filterBtn', backgroundColor: cs.surface, foregroundColor: const Color(0xFF366CB6), elevation: 4,
                  onPressed: () {
                    // 之前用 % 3，导致"已看完/弃番"永远选不到。
                    setState(() => _filterMode = (_filterMode + 1) % _filterNames.length);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('筛选：${_filterNames[_filterMode]}'), duration: const Duration(milliseconds: 800), behavior: SnackBarBehavior.floating, width: 180));
                  },
                  child: Icon(_filterIcons[_filterMode]),
                ),
              ]),
            ]),
          ),
        ],
      ),
      floatingActionButton: Column(mainAxisSize: MainAxisSize.min, children: [
        FloatingActionButton.small(
          heroTag: 'historyBtn', backgroundColor: Colors.blueGrey, foregroundColor: Colors.white,
          onPressed: () => Navigator.push(
            context,
            PageRouteBuilder<void>(
              pageBuilder: (context, animation, secondaryAnimation) => const HistoryPage(),
              transitionDuration: const Duration(milliseconds: 220),
              reverseTransitionDuration: const Duration(milliseconds: 200),
              transitionsBuilder: (context, animation, secondaryAnimation, child) {
                final slide = Tween<Offset>(
                  begin: const Offset(1, 0),
                  end: Offset.zero,
                ).chain(CurveTween(curve: Curves.easeOutCubic));
                return SlideTransition(position: animation.drive(slide), child: child);
              },
            ),
          ),
          child: const Icon(Icons.history),
        ),
        const SizedBox(height: 12),
        FloatingActionButton(heroTag: 'addBtn', onPressed: _addAnime, child: const Icon(Icons.add)),
      ]),
    );
  }
}

// ==================== 页面三：个人界面 ====================

/// 时间轴上的一个作品：title + 若干时间段（已合并）。
class _TimelineWork {
  final String title;
  final List<DateTimeRange> spans;
  const _TimelineWork({required this.title, required this.spans});
}

/// 时间轴的几何信息：首月、月份数、每月像素宽度、左侧留位。
/// 横条绘制和底部固定月份刻度共用同一份，保证对齐。
class _TimelineAxis {
  final DateTime firstMonth;
  final int monthCount;
  final double pxPerMonth;
  final double gutter;
  final double contentWidth;
  const _TimelineAxis({
    required this.firstMonth,
    required this.monthCount,
    required this.pxPerMonth,
    required this.gutter,
    required this.contentWidth,
  });
  DateTime monthAt(int index) => DateTime(firstMonth.year, firstMonth.month + index, 1);
}

/// 下滑时置顶的「观看作品时间轴」标题 + 描述文字（文字内容由外部传入）。
class _TimelineHeaderDelegate extends SliverPersistentHeaderDelegate {
  final String title;
  final String subtitle;
  final TextStyle titleStyle;
  final TextStyle subtitleStyle;
  final Color background;
  final Key? headerKey;

  const _TimelineHeaderDelegate({
    required this.title,
    required this.subtitle,
    required this.titleStyle,
    required this.subtitleStyle,
    required this.background,
    this.headerKey,
  });

  @override
  double get minExtent => 62.0;

  @override
  double get maxExtent => 62.0;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return Container(
      key: headerKey,
      color: background,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: titleStyle),
          const SizedBox(height: 4),
          Text(subtitle, style: subtitleStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _TimelineHeaderDelegate oldDelegate) {
    return oldDelegate.title != title ||
        oldDelegate.subtitle != subtitle ||
        oldDelegate.titleStyle != titleStyle ||
        oldDelegate.subtitleStyle != subtitleStyle ||
        oldDelegate.background != background ||
        oldDelegate.headerKey != headerKey;
  }
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => ProfilePageState();
}

class ProfilePageState extends State<ProfilePage> {
  final ScrollController _heatmapScrollController = ScrollController();
  final ScrollController _timelineScrollController = ScrollController();
  final ScrollController _monthAxisScrollController = ScrollController();
  final ScrollController _profileScrollController = ScrollController();
  final GlobalKey _timelineHeaderKey = GlobalKey();
  bool _showTimelineAxis = false;
  Map<String, int> _dailyMinutes = {};
  List<Map<String, dynamic>> _dailyLogs = [];
  bool _isLoading = true;

  String _profileName = '昵称';
  String _profileSignature = '签名';
  String _avatarPath = '';

  /// 时间轴用：从 animeList 读出来的作品记录（含记录级 / 分卷级 sessions）。
  List<Map<String, dynamic>> _animeList = [];

  /// 时间段筛选：week / month / year / custom。
  String _rangePreset = 'month';
  DateTime _rangeAnchor = DateTime.now();
  DateTime? _customStart;
  DateTime? _customEnd;

  /// 时间轴当前显示的分类：番剧 / 漫画 / 小说，互不混排。
  String _timelineCategory = '番剧';

  @override
  void initState() {
    super.initState();
    themeController.addListener(_onThemeChanged);
    _timelineScrollController.addListener(_syncMonthAxisScroll);
    _profileScrollController.addListener(_updateTimelineAxisVisibility);
    loadHeatmapData();
    loadProfileData();
  }

  /// 只有向下滑到时间轴区域（置顶 header 进入视口）时才在底部显示月份刻度；
  /// 滚回上方时隐藏。
  void _updateTimelineAxisVisibility() {
    final headerContext = _timelineHeaderKey.currentContext;
    final rootBox = context.findRenderObject();
    var visible = false;
    if (headerContext != null && rootBox is RenderBox && rootBox.hasSize) {
      final headerBox = headerContext.findRenderObject();
      if (headerBox is RenderBox && headerBox.hasSize) {
        final headerTop = headerBox.localToGlobal(Offset.zero).dy;
        final rootTop = rootBox.localToGlobal(Offset.zero).dy;
        visible = headerTop < rootTop + rootBox.size.height &&
            headerTop + headerBox.size.height > rootTop;
      }
    }
    if (visible != _showTimelineAxis) {
      setState(() => _showTimelineAxis = visible);
      if (visible) {
        // 刻度条刚挂载时 controller 还没有 client；下一帧立即对齐时间轴当前偏移。
        WidgetsBinding.instance.addPostFrameCallback((_) => _syncMonthAxisScroll());
      }
    }
  }

  /// 底部固定的月份刻度跟着时间轴的横向滚动走。
  void _syncMonthAxisScroll() {
    if (!_timelineScrollController.hasClients || !_monthAxisScrollController.hasClients) return;
    final position = _monthAxisScrollController.position;
    var target = _timelineScrollController.offset;
    if (target > position.maxScrollExtent) target = position.maxScrollExtent;
    if (target < position.minScrollExtent) target = position.minScrollExtent;
    if ((position.pixels - target).abs() > 0.5) {
      _monthAxisScrollController.jumpTo(target);
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    themeController.removeListener(_onThemeChanged);
    _timelineScrollController.dispose();
    _monthAxisScrollController.dispose();
    _profileScrollController.dispose();
    _heatmapScrollController.dispose();
    super.dispose();
  }

  Future<void> _toggleDarkMode(bool value) async {
    await themeController.setDarkMode(value);
  }

  Future<void> loadProfileData() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _profileName = prefs.getString('profile_name') ?? '昵称';
      _profileSignature = prefs.getString('profile_signature') ?? '签名';
      _avatarPath = prefs.getString('profile_avatar') ?? '';
    });
  }

  Future<void> _saveProfile() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString('profile_name', _profileName);
    await prefs.setString('profile_signature', _profileSignature);
    await prefs.setString('profile_avatar', _avatarPath);
  }

  Future<void> _pickAvatar() async {
    final ImagePicker picker = ImagePicker();
    final XFile? image = await picker.pickImage(source: ImageSource.gallery);
    if (image != null && mounted) {
      setState(() => _avatarPath = image.path);
      _saveProfile();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('头像已更新'), duration: Duration(milliseconds: 800)));
    }
  }

  // 之前这里创建的控制器从未 dispose，每改一次名字/签名泄漏一个。
  // 现在把 dispose 挪到方法体末尾，并用 _scheduleControllerDispose 等路由真正退出。
  Future<void> _editText(String key, String title) async {
    final TextEditingController controller = TextEditingController(text: key == 'profile_name' ? _profileName : _profileSignature);
    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(controller: controller, decoration: InputDecoration(hintText: key == 'profile_name' ? '输入新名字' : '输入新签名')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(onPressed: () {
            if (controller.text.isNotEmpty) {
              setState(() {
                if (key == 'profile_name') _profileName = controller.text.trim();
                else _profileSignature = controller.text.trim();
              });
              _saveProfile();
            }
            Navigator.pop(context);
          }, child: const Text('保存')),
        ],
      ),
    );
    _scheduleControllerDispose([controller]);
  }

  Future<void> loadHeatmapData() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString('dailyLogs');
    final Map<String, int> minutesMap = {};
    final List<Map<String, dynamic>> rawLogs = [];
    if (jsonString != null && jsonString.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(jsonString);
        if (decoded is List) {
          for (final log in decoded) {
            if (log is! Map) continue;
            final map = Map<String, dynamic>.from(log);
            final date = map['date']?.toString() ?? '';
            if (date.isEmpty) continue;
            final duration = int.tryParse((map['duration'] ?? 0).toString()) ?? 0;
            map['date'] = date;
            map['duration'] = duration;
            rawLogs.add(map);
            minutesMap[date] = (minutesMap[date] ?? 0) + duration;
          }
        }
      } catch (e) {
        debugPrint('读取 dailyLogs 失败: $e');
      }
    }
    final List<Map<String, dynamic>> records = [];
    final animeString = prefs.getString('animeList');
    if (animeString != null && animeString.trim().isNotEmpty) {
      try {
        final decodedAnime = jsonDecode(animeString);
        if (decodedAnime is List) {
          for (final e in decodedAnime) {
            if (e is Map) records.add(Map<String, dynamic>.from(e));
          }
        }
      } catch (e) {
        debugPrint('读取 animeList 失败: $e');
      }
    }
    if (!mounted) return;
    setState(() { _dailyLogs = rawLogs; _dailyMinutes = minutesMap; _animeList = records; _isLoading = false; });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_heatmapScrollController.hasClients) _heatmapScrollController.jumpTo(_heatmapScrollController.position.maxScrollExtent);
    });
  }

  void _showDateDetails(String dateStr) {
    final dayLogs = _dailyLogs.where((log) => log['date'] == dateStr).toList();
    final totalMinutes = dayLogs.fold<int>(
      0,
      (total, log) => total + (int.tryParse((log['duration'] ?? 0).toString()) ?? 0),
    );
    final totalHours = totalMinutes ~/ 60;
    final remainingMinutes = totalMinutes % 60;
    final totalText = totalHours > 0
        ? '$totalHours 小时 $remainingMinutes 分钟'
        : '$totalMinutes 分钟';
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('日期：$dateStr'),
        content: SizedBox(
          width: double.maxFinite,
          height: dayLogs.isEmpty ? 105 : 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '当日总时长：$totalText',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Theme.of(context).colorScheme.onPrimaryContainer,
                  ),
                ),
              ),
              if (dayLogs.isEmpty)
                const Expanded(child: Center(child: Text('这一天没有观看记录')))
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: dayLogs.length,
                    itemBuilder: (context, index) {
                      final log = dayLogs[index];
                      return ListTile(
                        title: Text(log['title']?.toString() ?? '未命名记录'),
                        trailing: Text(
                          '${log['duration']} 分钟',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('关闭'))],
      ),
    );
  }

  // ==================== 时间段筛选 ====================

  DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

  DateTime get _rangeStart {
    final anchor = _dateOnly(_rangeAnchor);
    switch (_rangePreset) {
      case 'week':
        return anchor.subtract(Duration(days: anchor.weekday - 1));
      case 'year':
        return DateTime(anchor.year, 1, 1);
      case 'custom':
        return _dateOnly(_customStart ?? _dateOnly(DateTime.now()).subtract(const Duration(days: 29)));
      case 'month':
      default:
        return DateTime(anchor.year, anchor.month, 1);
    }
  }

  DateTime get _rangeEnd {
    final anchor = _dateOnly(_rangeAnchor);
    switch (_rangePreset) {
      case 'week':
        return _rangeStart.add(const Duration(days: 6));
      case 'year':
        return DateTime(anchor.year, 12, 31);
      case 'custom':
        var end = _dateOnly(_customEnd ?? _dateOnly(DateTime.now()));
        if (end.isBefore(_rangeStart)) end = _rangeStart;
        return end;
      case 'month':
      default:
        return DateTime(anchor.year, anchor.month + 1, 0);
    }
  }

  Future<void> _pickCustomRange() async {
    final now = _dateOnly(DateTime.now());
    var start = _dateOnly(_customStart ?? now.subtract(const Duration(days: 29)));
    var end = _dateOnly(_customEnd ?? now);
    if (end.isBefore(start)) end = start;
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now.add(const Duration(days: 365)),
      initialDateRange: DateTimeRange(start: start, end: end),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _customStart = _dateOnly(picked.start);
      _customEnd = _dateOnly(picked.end);
      _rangePreset = 'custom';
    });
  }

  void _selectRangePreset(String preset) {
    if (preset == 'custom') {
      _pickCustomRange();
      return;
    }
    setState(() {
      _rangePreset = preset;
      _rangeAnchor = DateTime.now();
    });
  }

  void _shiftRange(int step) {
    if (_rangePreset == 'custom') return;
    setState(() {
      final anchor = _rangeAnchor;
      switch (_rangePreset) {
        case 'week':
          _rangeAnchor = anchor.add(Duration(days: 7 * step));
          break;
        case 'year':
          _rangeAnchor = DateTime(anchor.year + step, anchor.month, 1);
          break;
        default:
          _rangeAnchor = DateTime(anchor.year, anchor.month + step, 1);
      }
    });
  }

  String _rangeTitle(DateTime start, DateTime end) {
    if (_rangePreset == 'month') return '${start.year}年${start.month}月';
    if (_rangePreset == 'year') return '${start.year}年';
    return '${_formatDate(start)} ~ ${_formatDate(end)}';
  }

  /// 按时间段筛选的列表只显示番剧：标题对应到小说 / 漫画记录（且没有同名番剧记录）的
  /// 手动观看记录会被过滤掉；对不上任何记录的标题照常显示。
  bool _isAnimeLog(Map<String, dynamic> log) {
    final title = log['title']?.toString().trim() ?? '';
    if (title.isEmpty) return true;
    var isAnime = false;
    var isOther = false;
    for (final record in _animeList) {
      if ((record['title']?.toString().trim() ?? '') != title) continue;
      if ((record['category']?.toString() ?? '番剧') == '番剧') {
        isAnime = true;
      } else {
        isOther = true;
      }
    }
    if (isAnime) return true;
    return !isOther;
  }

  /// 手动输入的观看记录（dailyLogs）里落在区间内、且属于番剧的条目。
  List<Map<String, dynamic>> _logsBetween(DateTime start, DateTime end) {
    final result = <Map<String, dynamic>>[];
    for (final log in _dailyLogs) {
      final date = _parseYmd(log['date']?.toString() ?? '');
      if (date == null) continue;
      if (date.isBefore(start) || date.isAfter(end)) continue;
      if (!_isAnimeLog(log)) continue;
      result.add(log);
    }
    result.sort((a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
    return result;
  }

  // ==================== 观看作品时间轴 ====================

  /// 收集指定分类（番剧 / 漫画 / 小说）全部作品的时间段（不受时间段筛选影响）：
  /// 记录级 sessions + 各分卷 sessions。同名作品合并到同一行，重叠/相邻的段合并成一段。
  List<_TimelineWork> _timelineWorks(String category) {
    final grouped = <String, List<DateTimeRange>>{};
    for (final record in _animeList) {
      if ((record['category']?.toString() ?? '番剧') != category) continue;
      final rawTitle = record['title']?.toString().trim() ?? '';
      final title = rawTitle.isEmpty ? '未命名' : rawTitle;
      final spans = grouped.putIfAbsent(title, () => <DateTimeRange>[]);

      void addSessions(dynamic raw) {
        if (raw is! List) return;
        for (final session in raw) {
          if (session is! Map) continue;
          final parsedStart = _parseYmd(session['start']?.toString() ?? '');
          final parsedEnd = _parseYmd(session['end']?.toString() ?? '');
          if (parsedStart == null && parsedEnd == null) continue;
          var start = parsedStart ?? parsedEnd!;
          var end = parsedEnd ?? parsedStart!;
          if (end.isBefore(start)) {
            final tmp = start;
            start = end;
            end = tmp;
          }
          spans.add(DateTimeRange(start: start, end: end));
        }
      }

      addSessions(record['sessions']);
      final volumes = record['volumes'];
      if (volumes is List) {
        for (final volume in volumes) {
          if (volume is Map) addSessions(volume['sessions']);
        }
      }
    }

    final works = <_TimelineWork>[];
    grouped.forEach((title, spans) {
      if (spans.isEmpty) return;
      spans.sort((a, b) => a.start.compareTo(b.start));
      final merged = <DateTimeRange>[];
      for (final span in spans) {
        if (merged.isEmpty) {
          merged.add(span);
          continue;
        }
        final last = merged.last;
        if (!span.start.isAfter(last.end.add(const Duration(days: 1)))) {
          final newEnd = span.end.isAfter(last.end) ? span.end : last.end;
          merged[merged.length - 1] = DateTimeRange(start: last.start, end: newEnd);
        } else {
          merged.add(span);
        }
      }
      works.add(_TimelineWork(title: title, spans: merged));
    });
    works.sort((a, b) => a.spans.first.start.compareTo(b.spans.first.start));
    return works;
  }

  Widget _buildRangeFilter(DateTime start, DateTime end) {
    const presets = <String, String>{'week': '周', 'month': '月', 'year': '年', 'custom': '自由'};
    final canShift = _rangePreset != 'custom';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 8, runSpacing: 4, children: [
        for (final entry in presets.entries)
          ChoiceChip(
            label: Text(entry.value),
            selected: _rangePreset == entry.key,
            onSelected: (_) => _selectRangePreset(entry.key),
          ),
      ]),
      Row(children: [
        IconButton(
          tooltip: '上一段',
          icon: const Icon(Icons.chevron_left),
          onPressed: canShift ? () => _shiftRange(-1) : null,
        ),
        Expanded(
          child: Text(
            _rangeTitle(start, end),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        IconButton(
          tooltip: '下一段',
          icon: const Icon(Icons.chevron_right),
          onPressed: canShift ? () => _shiftRange(1) : null,
        ),
      ]),
    ]);
  }

  /// 把筛选出来的手动记录按标题合并：同名条目的时长相加、日期去重。
  List<({String title, int duration, List<String> dates})> _mergeLogsByTitle(List<Map<String, dynamic>> logs) {
    final grouped = <String, ({String title, int duration, List<String> dates})>{};
    for (final log in logs) {
      final rawTitle = log['title']?.toString().trim() ?? '';
      final title = rawTitle.isEmpty ? '未命名记录' : rawTitle;
      final duration = int.tryParse((log['duration'] ?? 0).toString()) ?? 0;
      final date = log['date']?.toString() ?? '';
      final current = grouped[title];
      if (current == null) {
        grouped[title] = (title: title, duration: duration, dates: [if (date.isNotEmpty) date]);
      } else {
        final dates = [...current.dates];
        if (date.isNotEmpty && !dates.contains(date)) dates.add(date);
        grouped[title] = (title: title, duration: current.duration + duration, dates: dates);
      }
    }
    // logs 已按日期倒序，Map 保留插入顺序 → 最近出现的同名项排在前面。
    return grouped.values.toList();
  }

  String _durationText(int minutes) {
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    if (hours == 0) return '$rest 分钟';
    return rest == 0 ? '$hours 小时' : '$hours 小时 $rest 分钟';
  }

  Widget _buildRangeLogs(List<Map<String, dynamic>> logs) {
    final cs = Theme.of(context).colorScheme;
    final merged = _mergeLogsByTitle(logs);
    final total = merged.fold<int>(0, (sum, item) => sum + item.duration);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('共 ${merged.length} 项 · 合计 ${_durationText(total)}', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
      if (merged.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(child: Text('这个时间段没有观看记录', style: TextStyle(color: cs.onSurfaceVariant))),
        )
      else
        ...merged.take(100).map((item) {
          final dates = [...item.dates]..sort();
          final datesText = dates.isEmpty
              ? ''
              : (dates.length == 1 ? dates.first : '${dates.first} ~ ${dates.last}（${dates.length} 天）');
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history, size: 20, color: Color(0xFF366CB6)),
            title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(datesText),
            trailing: Text(_durationText(item.duration), style: const TextStyle(fontWeight: FontWeight.bold)),
          );
        }),
      if (merged.length > 100)
        Text('仅显示前 100 项', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
    ]);
  }

  int _timelineSpanDays(DateTimeRange span) => span.end.difference(span.start).inDays + 1;

  /// 点名字：全称 + 最早~最晚 + 累计持续时间；点横条：全称 + 这段起止 + 这段时间。
  void _showTimelineDetail(String title, List<DateTimeRange> spans, {DateTimeRange? span}) {
    final totalDays = spans.fold<int>(0, (sum, item) => sum + _timelineSpanDays(item));
    final shown = span ?? DateTimeRange(start: spans.first.start, end: spans.last.end);
    final detail = span == null
        ? '累计持续时间：$totalDays 天${spans.length > 1 ? '（${spans.length} 段）' : ''}'
        : '持续时间：${_timelineSpanDays(span)} 天';
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${_formatDate(shown.start)} ~ ${_formatDate(shown.end)}'),
            const SizedBox(height: 8),
            Text(detail, style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('关闭')),
        ],
      ),
    );
  }

  /// 由作品时间段算出时间轴几何（全量时间，不受上方筛选影响）。
  _TimelineAxis? _timelineAxisFor(List<_TimelineWork> works) {
    if (works.isEmpty) return null;
    var firstDay = works.first.spans.first.start;
    var lastDay = works.first.spans.first.end;
    for (final work in works) {
      for (final span in work.spans) {
        if (span.start.isBefore(firstDay)) firstDay = span.start;
        if (span.end.isAfter(lastDay)) lastDay = span.end;
      }
    }
    final firstMonth = DateTime(firstDay.year, firstDay.month, 1);
    final lastMonth = DateTime(lastDay.year, lastDay.month, 1);
    final monthCount = (lastMonth.year - firstMonth.year) * 12 + lastMonth.month - firstMonth.month + 1;
    final double pxPerMonth = monthCount <= 3
        ? 192.0
        : monthCount <= 12
            ? 104.0
            : 72.0;
    const double labelWidth = 96.0;
    const double gutter = labelWidth + 10.0;
    final double rawWidth = monthCount * pxPerMonth;
    final double chartWidth = rawWidth < 120.0 ? 120.0 : rawWidth;
    return _TimelineAxis(
      firstMonth: firstMonth,
      monthCount: monthCount,
      pxPerMonth: pxPerMonth,
      gutter: gutter,
      contentWidth: gutter + chartWidth,
    );
  }

  Widget _buildTimeline(String category) {
    final cs = Theme.of(context).colorScheme;
    final works = _timelineWorks(category);
    if (works.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 24),
        alignment: Alignment.center,
        child: Text('还没有记录下观看的$category作品', style: TextStyle(color: cs.onSurfaceVariant)),
      );
    }
    final axis = _timelineAxisFor(works)!;
    final firstMonth = axis.firstMonth;
    final monthCount = axis.monthCount;
    final pxPerMonth = axis.pxPerMonth;
    const double rowHeight = 30.0;
    const double barHeight = 12.0;
    const double labelWidth = 96.0;
    final gutter = axis.gutter;
    final contentWidth = axis.contentWidth;
    final double rowsHeight = works.length * rowHeight;

    // 以「月」为刻度：横坐标 = 月序号 + 当月内的比例位置。
    double monthIndex(DateTime date) =>
        ((date.year - firstMonth.year) * 12 + (date.month - firstMonth.month)).toDouble();
    double xOf(DateTime date) {
      final daysInMonth = DateTime(date.year, date.month + 1, 0).day;
      return gutter + (monthIndex(date) + (date.day - 1) / daysInMonth) * pxPerMonth;
    }

    double xEndOf(DateTime date) {
      final daysInMonth = DateTime(date.year, date.month + 1, 0).day;
      return gutter + (monthIndex(date) + date.day / daysInMonth) * pxPerMonth;
    }

    double barWidth(DateTimeRange span) {
      final w = xEndOf(span.end) - xOf(span.start);
      return w < 3.0 ? 3.0 : w;
    }

    return SingleChildScrollView(
      controller: _timelineScrollController,
      scrollDirection: Axis.horizontal,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: contentWidth,
          height: rowsHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i <= monthCount; i++)
                Positioned(
                  left: gutter + i * pxPerMonth >= contentWidth ? contentWidth - 1 : gutter + i * pxPerMonth,
                  top: 0,
                  bottom: 0,
                  child: Container(width: 1, color: cs.outlineVariant.withAlpha(120)),
                ),
              for (var i = 0; i < works.length; i++)
                Positioned(
                  left: xOf(works[i].spans.first.start) - labelWidth - 6,
                  top: i * rowHeight,
                  width: labelWidth,
                  height: rowHeight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showTimelineDetail(works[i].title, works[i].spans),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        works[i].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                ),
              for (var i = 0; i < works.length; i++)
                for (final span in works[i].spans)
                  Positioned(
                    left: xOf(span.start),
                    top: i * rowHeight,
                    width: barWidth(span) < 24.0 ? 24.0 : barWidth(span),
                    height: rowHeight,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _showTimelineDetail(works[i].title, works[i].spans, span: span),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: SizedBox(
                          width: barWidth(span),
                          height: barHeight,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xFF4DD0E1),
                              borderRadius: BorderRadius.circular(barHeight / 2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
      ]),
    );
  }

  /// 屏幕底部固定的年份/月份刻度（位于底部导航栏上方），横向位置与时间轴同步。
  Widget _buildMonthAxisBar(_TimelineAxis axis) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      height: 34,
      width: double.infinity,
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant.withAlpha(120))),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: SingleChildScrollView(
        controller: _monthAxisScrollController,
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: SizedBox(
          width: axis.contentWidth,
          height: 30,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var i = 0; i < axis.monthCount; i++)
                Positioned(
                  left: axis.gutter + i * axis.pxPerMonth + 2,
                  top: 2,
                  child: Text('${axis.monthAt(i).month}月', style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant)),
                ),
              for (var i = 0; i < axis.monthCount; i++)
                if (i == 0 || axis.monthAt(i).month == 1)
                  Positioned(
                    left: axis.gutter + i * axis.pxPerMonth + 2,
                    top: 17,
                    child: Text(
                      '${axis.monthAt(i).year}年',
                      style: TextStyle(fontSize: 10, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final start = _rangeStart;
    final end = _rangeEnd;
    final logs = _logsBetween(start, end);
    final axis = _timelineAxisFor(_timelineWorks(_timelineCategory));

    return LayoutBuilder(builder: (context, constraints) {
      // 时间轴分段至少占满「视口高度 - 置顶 header 高度」，
      // 这样即使作品很少，下滑也能把 header 推到顶部并钉住。
      final double minTimelineSectionHeight = constraints.maxHeight - 70;
      return Stack(
      children: [
        NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            _updateTimelineAxisVisibility();
            if (notification is ScrollEndNotification) {
              // 边界回弹 / 物理校正可能不触发 ScrollController 的 listener，帧后再校正一次。
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _updateTimelineAxisVisibility();
              });
            }
            return false;
          },
          child: CustomScrollView(
          controller: _profileScrollController,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(child: Column(children: [
                    GestureDetector(
                      onTap: _pickAvatar,
                      child: CircleAvatar(
                        radius: 40, backgroundColor: const Color(0xFFD0E2F5),
                        backgroundImage: _avatarPath.isNotEmpty ? FileImage(File(_avatarPath)) : null,
                        child: _avatarPath.isEmpty ? const Icon(Icons.person, size: 50, color: Color(0xFF366CB6)) : null,
                      ),
                    ),
                    const SizedBox(height: 16),
                    GestureDetector(
                      onTap: () => _editText('profile_name', '修改名字'),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(_profileName, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                        const SizedBox(width: 6),
                        const Icon(Icons.edit, size: 16, color: Colors.grey),
                      ]),
                    ),
                    const SizedBox(height: 8),
                    GestureDetector(
                      onTap: () => _editText('profile_signature', '修改签名'),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(_profileSignature, style: const TextStyle(color: Colors.grey)),
                        const SizedBox(width: 6),
                        const Icon(Icons.edit, size: 14, color: Colors.grey),
                      ]),
                    ),
                    const SizedBox(height: 12),
                    const Text('github.com/NGng127\n新番列表:https://acgntaiwan.github.io/Anime-List', style: TextStyle(color: Colors.grey, fontSize: 13), textAlign: TextAlign.center),
                  ])),
                  const SizedBox(height: 24),
                  Card(
                    child: SwitchListTile(
                      secondary: Icon(
                        themeController.isDarkMode ? Icons.dark_mode : Icons.light_mode,
                      ),
                      title: const Text('深色模式'),
                      subtitle: Text(themeController.isDarkMode ? '已开启' : '跟随浅色主题'),
                      value: themeController.isDarkMode,
                      onChanged: _toggleDarkMode,
                    ),
                  ),
                  const SizedBox(height: 30),
                  const Text('观看记录', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 16),
                  _isLoading ? const Center(child: CircularProgressIndicator()) : _buildHeatmap(),
                  const SizedBox(height: 20),
                  Builder(builder: (context) {
                    final emptyCell = Theme.of(context).colorScheme.surfaceContainerHighest;
                    return Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      const Text('少', style: TextStyle(fontSize: 12, color: Colors.grey)),
                      const SizedBox(width: 4),
                      _buildLegendBox(emptyCell),
                      _buildLegendBox(const Color.fromARGB(255, 150, 224, 229)),
                      _buildLegendBox(const Color.fromARGB(255, 111, 187, 201)),
                      _buildLegendBox(const Color.fromARGB(255, 35, 108, 154)),
                      _buildLegendBox(const Color.fromARGB(255, 12, 34, 74)),
                      const SizedBox(width: 4),
                      const Text('多', style: TextStyle(fontSize: 12, color: Colors.grey)),
                    ]);
                  }),
                  const SizedBox(height: 24),
                  const Text('按时间段筛选', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  _buildRangeFilter(start, end),
                  const SizedBox(height: 8),
                  _buildRangeLogs(logs),
                  const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _TimelineHeaderDelegate(
                title: '观看作品时间轴',
                subtitle: '按分类分开显示观看时间',
                titleStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                subtitleStyle: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                background: cs.surface,
                headerKey: _timelineHeaderKey,
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              sliver: SliverToBoxAdapter(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minTimelineSectionHeight),
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                  Wrap(spacing: 8, children: [
                    for (final cat in const ['番剧', '漫画', '小说'])
                      ChoiceChip(
                        label: Text(cat),
                        selected: _timelineCategory == cat,
                        onSelected: (_) => setState(() => _timelineCategory = cat),
                      ),
                  ]),
                  const SizedBox(height: 8),
                  _buildTimeline(_timelineCategory),
                  SizedBox(height: axis == null ? 16 : 52),
                  ],
                ),
                ),
              ),
            ),
          ],
        ),
        ),
        if (axis != null && _showTimelineAxis)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildMonthAxisBar(axis),
          ),
      ],
      );
    });
  }

  Widget _buildLegendBox(Color color) {
    return Container(width: 12, height: 12, margin: const EdgeInsets.symmetric(horizontal: 2), decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)));
  }

  Widget _buildHeatmap() {
    const double cellSize = 22.0;
    final now = DateTime.now();
    final emptyCell = Theme.of(context).colorScheme.surfaceContainerHighest;
    DateTime earliest = now.subtract(const Duration(days: 364));
    if (_dailyMinutes.isNotEmpty) {
      final dates = _dailyMinutes.keys.map((e) => DateTime.tryParse(e)).whereType<DateTime>().toList();
      dates.sort();
      if (dates.first.isBefore(earliest)) earliest = dates.first;
    }
    final startDate = earliest.subtract(Duration(days: earliest.weekday - 1));
    final totalDays = now.difference(startDate).inDays + 1;
    final totalWeeks = (totalDays / 7).ceil();

    return SingleChildScrollView(
      controller: _heatmapScrollController,
      scrollDirection: Axis.horizontal,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Column(children: [
          const SizedBox(height: 40),
          ...['一', '二', '三', '四', '五', '六', '日'].map((day) => SizedBox(height: cellSize, child: Text(day, style: const TextStyle(fontSize: 10, color: Colors.grey)))),
        ]),
        const SizedBox(width: 4),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: totalWeeks * cellSize,
            height: 14,
            child: Stack(
              clipBehavior: Clip.none,
              children: List.generate(totalWeeks, (weekIndex) {
                final weekDate = startDate.add(Duration(days: weekIndex * 7));
                bool showYear = weekIndex == 0;
                if (weekIndex > 0) {
                  final prevWeekDate = startDate.add(Duration(days: (weekIndex - 1) * 7));
                  if (weekDate.year != prevWeekDate.year) showYear = true;
                }
                if (!showYear) return const SizedBox.shrink();
                return Positioned(
                  left: weekIndex * cellSize,
                  top: 0,
                  child: Text('${weekDate.year}', style: const TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                );
              }),
            ),
          ),
          const SizedBox(height: 4),
          Row(children: List.generate(totalWeeks, (weekIndex) {
            final weekDate = startDate.add(Duration(days: weekIndex * 7));
            if (weekDate.day <= 7) {
              return SizedBox(width: cellSize, child: Text('${weekDate.month}月', style: const TextStyle(fontSize: 9, color: Colors.grey), softWrap: false, overflow: TextOverflow.clip));
            }
            return const SizedBox(width: cellSize);
          })),
          const SizedBox(height: 4),
          Row(children: List.generate(totalWeeks, (weekIndex) {
            return Column(children: List.generate(7, (dayIndex) {
              final cellDate = startDate.add(Duration(days: weekIndex * 7 + dayIndex));
              final dateStr = _formatDate(cellDate);
              final minutes = _dailyMinutes[dateStr] ?? 0;
              if (cellDate.isAfter(now)) {
                return Container(width: 20, height: 20, margin: const EdgeInsets.all(1), decoration: BoxDecoration(color: Colors.transparent, borderRadius: BorderRadius.circular(3)));
              }
              return GestureDetector(
                onTap: () => _showDateDetails(dateStr),
                child: Container(width: 20, height: 20, margin: const EdgeInsets.all(1), decoration: BoxDecoration(color: _getColorForMinutes(minutes, emptyCell), borderRadius: BorderRadius.circular(3))),
              );
            }));
          })),
        ]),
      ]),
    );
  }

  Color _getColorForMinutes(int minutes, Color emptyColor) {
    if (minutes == 0) return emptyColor;
    if (minutes <= 30) return const Color(0xFF96E0E5);
    if (minutes <= 60) return const Color(0xFF6FBBC9);
    if (minutes <= 90) return const Color(0xFF236C9A);
    return const Color(0xFF0C224A);
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }
}

// ==================== 页面四：历史记录 ====================
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});
  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  List<Map<String, dynamic>> _dailyLogs = [];
  SharedPreferences? _prefs;
  DateTime _selectedDate = DateTime.now();
  DateTime? _filterDate;
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _durationController = TextEditingController();
  TextEditingController? _titleFieldController;

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  Future<void> _loadLogs() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString('dailyLogs');
    final loaded = <Map<String, dynamic>>[];
    if (jsonString != null && jsonString.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(jsonString);
        if (decoded is List) {
          for (final e in decoded) {
            if (e is Map) {
              final map = Map<String, dynamic>.from(e);
              map['date'] = map['date']?.toString() ?? '';
              map['title'] = map['title']?.toString() ?? '';
              map['duration'] = int.tryParse((map['duration'] ?? 0).toString()) ?? 0;
              loaded.add(map);
            }
          }
        }
      } catch (e) {
        debugPrint('读取 dailyLogs 失败: $e');
      }
    }
    loaded.sort((a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
    if (!mounted) return;
    _prefs = prefs;
    setState(() => _dailyLogs = loaded);
  }

  Future<void> _saveLogs() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setString('dailyLogs', jsonEncode(_dailyLogs));
  }

  List<String> get _allTitles => _dailyLogs.map((l) => l['title'].toString()).toSet().toList();

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(context: context, initialDate: _selectedDate, firstDate: DateTime(2020), lastDate: DateTime.now());
    if (picked != null && picked != _selectedDate) setState(() => _selectedDate = picked);
  }

  Future<void> _pickFilterDate() async {
    final DateTime? picked = await showDatePicker(context: context, initialDate: _filterDate ?? DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime.now());
    if (picked != null) setState(() => _filterDate = picked);
  }

  void _clearFilter() => setState(() => _filterDate = null);

  void _addLog() {
    final String titleText = _titleController.text.trim();
    if (titleText.isEmpty || _durationController.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请填写番剧名和时长')));
      return;
    }
    final duration = int.tryParse(_durationController.text);
    if (duration == null || duration <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('时长必须是正数')));
      return;
    }
    final dateStr = '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';
    setState(() {
      _dailyLogs.add({'date': dateStr, 'title': titleText, 'duration': duration});
      _dailyLogs.sort((a, b) => (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
    });
    _saveLogs();
    _titleController.clear();
    _titleFieldController?.clear();
    _durationController.clear();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('记录已添加')));
  }

  Future<void> _editLog(int index) async {
    final log = _dailyLogs[index];
    final titleCtrl = TextEditingController(text: log['title']?.toString() ?? '');
    final durationCtrl = TextEditingController(text: (log['duration'] ?? 0).toString());
    try {
      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('修改记录'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: '番剧名')),
            const SizedBox(height: 12),
            TextField(controller: durationCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '时长(分)')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            TextButton(onPressed: () {
              final newDuration = int.tryParse(durationCtrl.text);
              if (titleCtrl.text.trim().isNotEmpty && newDuration != null && newDuration > 0) {
                setState(() {
                  _dailyLogs[index]['title'] = titleCtrl.text.trim();
                  _dailyLogs[index]['duration'] = newDuration;
                });
                _saveLogs();
              }
              Navigator.pop(context);
            }, child: const Text('保存')),
          ],
        ),
      );
    } finally {
      _scheduleControllerDispose([titleCtrl, durationCtrl]);
    }
  }

  void _deleteLog(int index) {
    setState(() => _dailyLogs.removeAt(index));
    _saveLogs();
  }

  @override
  Widget build(BuildContext context) {
    List<Map<String, dynamic>> displayLogs = _dailyLogs;
    if (_filterDate != null) {
      String filterStr = '${_filterDate!.year}-${_filterDate!.month.toString().padLeft(2, '0')}-${_filterDate!.day.toString().padLeft(2, '0')}';
      displayLogs = _dailyLogs.where((log) => log['date'] == filterStr).toList();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('每日观看历史')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(children: [
            Row(children: [
              const Text('筛选日期: ', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              InkWell(
                onTap: _pickFilterDate,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(border: Border.all(color: Colors.grey), borderRadius: BorderRadius.circular(8)),
                  child: Text(_filterDate == null ? '全部' : '${_filterDate!.year}-${_filterDate!.month.toString().padLeft(2, '0')}-${_filterDate!.day.toString().padLeft(2, '0')}', style: const TextStyle(fontSize: 15)),
                ),
              ),
              if (_filterDate != null) ...[
                const SizedBox(width: 8),
                IconButton(icon: const Icon(Icons.clear, color: Colors.red), onPressed: _clearFilter, tooltip: '清除筛选'),
              ],
            ]),
            const SizedBox(height: 16),
            Row(children: [
              const Text('添加记录 - 日期: ', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              InkWell(
                onTap: _pickDate,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(border: Border.all(color: Colors.grey), borderRadius: BorderRadius.circular(8)),
                  child: Text('${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}', style: const TextStyle(fontSize: 15)),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                flex: 2,
                child: Autocomplete<String>(
                  optionsBuilder: (TextEditingValue tv) {
                    if (tv.text.isEmpty) return const Iterable<String>.empty();
                    return _allTitles.where((t) => t.toLowerCase().contains(tv.text.toLowerCase()));
                  },
                  onSelected: (sel) => _titleController.text = sel,
                  fieldViewBuilder: (context, controller, focusNode, onFieldSubmitted) {
                    _titleFieldController ??= controller;
                    return TextField(
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: (v) => _titleController.text = v,
                      decoration: const InputDecoration(labelText: '番剧名', hintText: '如: 轻音少女'),
                    );
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(flex: 1, child: TextField(controller: _durationController, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '时长(分)', hintText: '如: 30'))),
            ]),
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: ElevatedButton.icon(onPressed: _addLog, icon: const Icon(Icons.save), label: const Text('保存记录'))),
          ]),
        ),
        const Divider(height: 1),
        Expanded(
          child: displayLogs.isEmpty
              ? const Center(child: Text('暂无符合条件的记录', style: TextStyle(color: Colors.grey)))
              : ListView.builder(
                  itemCount: displayLogs.length,
                  itemBuilder: (context, index) {
                    final log = displayLogs[index];
                    final originalIndex = _dailyLogs.indexOf(log);
                    return ListTile(
                      leading: const Icon(Icons.check_circle_outline, color: Color(0xFF366CB6)),
                      title: Text(log['title']),
                      subtitle: Text('日期: ${log['date']}'),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text('${log['duration']} 分钟', style: const TextStyle(fontWeight: FontWeight.bold)),
                        IconButton(icon: const Icon(Icons.edit, color: Color(0xFF366CB6), size: 20), onPressed: () => _editLog(originalIndex)),
                        IconButton(icon: const Icon(Icons.delete, color: Colors.red, size: 20), onPressed: () => _deleteLog(originalIndex)),
                      ]),
                      onTap: () => _editLog(originalIndex),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class VolumeManagerPage extends StatefulWidget {
  final List<Map<String, dynamic>> volumes;

  const VolumeManagerPage({super.key, required this.volumes});

  @override
  State<VolumeManagerPage> createState() => _VolumeManagerPageState();
}

class _VolumeManagerPageState extends State<VolumeManagerPage> {
  static const List<String> _statuses = ['未开始', '阅读中', '已读', '弃读'];
  late List<Map<String, dynamic>> _volumes;

  @override
  void initState() {
    super.initState();
    _volumes = [
      for (int i = 0; i < widget.volumes.length; i++)
        _normalize(widget.volumes[i], i),
    ];
  }

  Map<String, dynamic> _normalize(dynamic raw, int index) {
    final v = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final rawStatus = v['status']?.toString();
    final status = _statuses.contains(rawStatus)
        ? rawStatus!
        : ((v['progress']?.toString().trim().isNotEmpty ?? false)
            ? '阅读中'
            : '未开始');
    return {
      'name': (v['name']?.toString().trim().isNotEmpty ?? false)
          ? v['name'].toString().trim()
          : '第${index + 1}卷',
      // 已读时不再保留进度显示。
      'progress': status == '已读' ? '' : (v['progress']?.toString() ?? ''),
      'status': status,
      'cover': v['cover']?.toString() ?? '',
      'note': v['note']?.toString() ?? '',
      'sessions': _normalizeSessions(v['sessions']),
    };
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case '阅读中':
        return Icons.menu_book;
      case '已读':
        return Icons.check_circle;
      case '弃读':
        return Icons.remove_circle;
      default:
        return Icons.radio_button_unchecked;
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case '阅读中':
        return Colors.blue;
      case '已读':
        return Colors.green;
      case '弃读':
        return Colors.grey;
      default:
        return Colors.grey.shade500;
    }
  }

  Future<void> _addVolume() async {
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      PageRouteBuilder<Map<String, dynamic>>(
        pageBuilder: (_, __, ___) => VolumeEditPage(
          volume: _normalize({
            'name': '第${_volumes.length + 1}卷',
            'progress': '',
            'status': '未开始',
            'cover': '',
            'note': '',
          }, _volumes.length),
          index: _volumes.length,
        ),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        transitionsBuilder: (_, __, ___, child) => child,
      ),
    );
    if (result != null && mounted) {
      setState(() => _volumes.add(_normalize(result, _volumes.length)));
    }
  }

  Future<void> _editVolume(int index) async {
    final result = await Navigator.of(context).push<Map<String, dynamic>>(
      PageRouteBuilder<Map<String, dynamic>>(
        pageBuilder: (_, __, ___) => VolumeEditPage(
          volume: _volumes[index],
          index: index,
        ),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        transitionsBuilder: (_, __, ___, child) => child,
      ),
    );
    if (result != null && mounted) {
      setState(() => _volumes[index] = _normalize(result, index));
    }
  }

  Future<void> _deleteVolume(int index) async {
    final name = _volumes[index]['name']?.toString() ?? '该分册';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除分册'),
        content: Text('确定要删除“$name”吗？\n删除后需要返回记录页面并保存，才会永久保存这个修改。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _volumes.removeAt(index));
    }
  }

  Widget _buildCover(String cover) {
    if (cover.isEmpty) {
      return const Icon(Icons.menu_book, size: 30, color: Colors.grey);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: cover.startsWith('http')
          ? Image.network(
              cover,
              width: 42,
              height: 56,
              fit: BoxFit.cover,
              headers: const {
                'Referer': 'https://bgm.tv/',
                'User-Agent': 'Mozilla/5.0',
              },
              errorBuilder: (c, e, s) => const Icon(
                Icons.menu_book,
                size: 30,
                color: Colors.grey,
              ),
            )
          : Image.file(
              File(cover),
              width: 42,
              height: 56,
              fit: BoxFit.cover,
              errorBuilder: (c, e, s) => const Icon(
                Icons.menu_book,
                size: 30,
                color: Colors.grey,
              ),
            ),
    );
  }

  void _finish() {
    Navigator.pop(
      context,
      [
        for (int i = 0; i < _volumes.length; i++) _normalize(_volumes[i], i),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // 允许系统右滑返回；页面转场使用上面的 FadeForwards，避免预测返回时缩小页面。
    return Scaffold(
      appBar: AppBar(
        title: const Text('分册管理'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: '取消并返回',
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          TextButton.icon(
            onPressed: _finish,
            icon: const Icon(Icons.check),
            label: const Text('完成'),
          ),
        ],
      ),
      body: _volumes.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.menu_book_outlined, size: 64, color: Colors.grey.shade400),
                  const SizedBox(height: 12),
                  const Text('还没有分册', style: TextStyle(fontSize: 16)),
                  const SizedBox(height: 8),
                  const Text('点击下方按钮添加第一卷', style: TextStyle(color: Colors.grey)),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              itemCount: _volumes.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final v = _volumes[index];
                final name = v['name']?.toString() ?? '第${index + 1}卷';
                final status = v['status']?.toString() ?? '未开始';
                final progress = v['progress']?.toString() ?? '';
                final note = v['note']?.toString() ?? '';
                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    leading: SizedBox(width: 48, height: 60, child: _buildCover(v['cover']?.toString() ?? '')),
                    title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(_statusIcon(status), size: 16, color: _statusColor(status)),
                              const SizedBox(width: 4),
                              Text(status, style: TextStyle(color: _statusColor(status))),
                              if (status != '已读' && progress.isNotEmpty) ...[
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    progress,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          if (note.isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(
                              note,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                            ),
                          ],
                        ],
                      ),
                    ),
                    trailing: PopupMenuButton<String>(
                      onSelected: (value) {
                        if (value == 'edit') _editVolume(index);
                        if (value == 'delete') _deleteVolume(index);
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'edit', child: Text('编辑')),
                        PopupMenuItem(value: 'delete', child: Text('删除')),
                      ],
                    ),
                    onTap: () => _editVolume(index),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addVolume,
        icon: const Icon(Icons.add),
        label: const Text('添加分册'),
      ),
      );
  }
}

class VolumeEditPage extends StatefulWidget {
  final Map<String, dynamic> volume;
  final int index;

  const VolumeEditPage({
    super.key,
    required this.volume,
    required this.index,
  });

  @override
  State<VolumeEditPage> createState() => _VolumeEditPageState();
}

class _VolumeEditPageState extends State<VolumeEditPage> {
  static const List<String> _statuses = ['未开始', '阅读中', '已读', '弃读'];
  late final TextEditingController _nameController;
  late final TextEditingController _progressController;
  late final TextEditingController _noteController;
  late String _status;
  late String _cover;
  late bool _finished;
  late List<Map<String, String>> _sessions;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.volume['name']?.toString() ?? '第${widget.index + 1}卷',
    );
    _progressController = TextEditingController(
      text: widget.volume['progress']?.toString() ?? '',
    );
    _noteController = TextEditingController(
      text: widget.volume['note']?.toString() ?? '',
    );
    _status = _statuses.contains(widget.volume['status']?.toString())
        ? widget.volume['status'].toString()
        : '未开始';
    _cover = widget.volume['cover']?.toString() ?? '';
    _finished = _status == '已读';
    if (_finished) _progressController.clear();
    _sessions = _normalizeSessions(widget.volume['sessions']);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _progressController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  IconData _statusIcon(String status) {
    switch (status) {
      case '阅读中':
        return Icons.menu_book;
      case '已读':
        return Icons.check_circle;
      case '弃读':
        return Icons.remove_circle;
      default:
        return Icons.radio_button_unchecked;
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case '阅读中':
        return Colors.blue;
      case '已读':
        return Colors.green;
      case '弃读':
        return Colors.grey;
      default:
        return Colors.grey.shade500;
    }
  }

  Future<void> _pickCover() async {
    final image = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (image != null && mounted) {
      setState(() => _cover = image.path);
    }
  }

  Future<void> _pickVolumeDate(int index, String key) async {
    final now = DateTime.now();
    final current = _parseYmd(_sessions[index][key] ?? '');
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? now,
      firstDate: DateTime(1900),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() => _sessions[index][key] = _formatYmd(picked));
  }

  Widget _buildVolumeDateField(int index, String key, String label) {
    final cs = Theme.of(context).colorScheme;
    final value = _sessions[index][key] ?? '';
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () => _pickVolumeDate(index, key),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            suffixIcon: const Icon(Icons.calendar_today, size: 18),
          ),
          child: Text(
            value.isEmpty ? '请选择日期' : value,
            style: TextStyle(
              fontSize: 14,
              color: value.isEmpty ? cs.onSurfaceVariant : cs.onSurface,
            ),
          ),
        ),
      ),
    );
  }

  void _save() {
    final result = <String, dynamic>{
      'name': _nameController.text.trim().isEmpty
          ? '第${widget.index + 1}卷'
          : _nameController.text.trim(),
      'progress': _finished ? '' : _progressController.text.trim(),
      'status': _finished ? '已读' : _status,
      'cover': _cover,
      'note': _noteController.text.trim(),
      'sessions': _normalizeSessions(_sessions),
    };
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    // 允许右滑返回；使用全局 FadeForwards 转场，不显示 predictive-back 缩放。
    return Scaffold(
      appBar: AppBar(
        title: Text(_nameController.text.trim().isEmpty
            ? '编辑分册'
            : _nameController.text.trim()),
        actions: [
          TextButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save),
            label: const Text('保存'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          TextField(
            controller: _nameController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: '卷名',
              hintText: '如 第一卷 / SS1 / 99.9 / 外传',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: CheckboxListTile(
              value: _finished,
              onChanged: (value) {
                final checked = value ?? false;
                setState(() {
                  _finished = checked;
                  if (checked) {
                    _status = '已读';
                    _progressController.clear();
                  } else if (_status == '已读') {
                    _status = '阅读中';
                  }
                });
              },
              title: const Text('读完'),
              subtitle: const Text('勾选后隐藏阅读进度，并将状态设为“已读”'),
              secondary: Icon(
                Icons.check_circle,
                color: _finished ? Colors.green : Colors.grey,
              ),
              controlAffinity: ListTileControlAffinity.trailing,
            ),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            initialValue: _statuses.contains(_status) ? _status : '未开始',
            decoration: const InputDecoration(
              labelText: '分册状态',
              border: OutlineInputBorder(),
            ),
            items: _statuses
                .map(
                  (s) => DropdownMenuItem(
                    value: s,
                    child: Row(
                      children: [
                        Icon(_statusIcon(s), size: 20, color: _statusColor(s)),
                        const SizedBox(width: 8),
                        Text(s),
                      ],
                    ),
                  ),
                )
                .toList(),
            onChanged: _finished
                ? null
                : (value) {
                    if (value != null) setState(() => _status = value);
                  },
          ),
          if (!_finished) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _progressController,
              decoration: const InputDecoration(
                labelText: '阅读进度',
                hintText: '如 第8话 / 127页 / 80%',
                border: OutlineInputBorder(),
              ),
            ),
          ],
          const SizedBox(height: 16),
          TextField(
            controller: _noteController,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: '备注（可选）',
              hintText: '记录这一卷的内容、收藏情况等',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          Row(children: [
            const Expanded(child: Text('观看记录（可多段）', style: TextStyle(fontWeight: FontWeight.bold))),
            TextButton.icon(
              onPressed: () => setState(() => _sessions.add({'start': '', 'end': ''})),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加记录'),
            ),
          ]),
          if (_sessions.isEmpty)
            Text('这一卷还没有观看记录', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant))
          else
            for (var i = 0; i < _sessions.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  _buildVolumeDateField(i, 'start', '开始日期'),
                  const SizedBox(width: 8),
                  _buildVolumeDateField(i, 'end', '结束日期'),
                  IconButton(
                    tooltip: '删除这段记录',
                    icon: const Icon(Icons.remove_circle, color: Colors.red),
                    onPressed: () => setState(() => _sessions.removeAt(i)),
                  ),
                ]),
              ),
          const SizedBox(height: 20),
          if (_cover.isNotEmpty)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: _cover.startsWith('http')
                    ? Image.network(
                        _cover,
                        width: 120,
                        height: 165,
                        fit: BoxFit.cover,
                        headers: const {
                          'Referer': 'https://bgm.tv/',
                          'User-Agent': 'Mozilla/5.0',
                        },
                        errorBuilder: (c, e, s) => const Icon(
                          Icons.menu_book,
                          size: 50,
                          color: Colors.grey,
                        ),
                      )
                    : Image.file(
                        File(_cover),
                        width: 120,
                        height: 165,
                        fit: BoxFit.cover,
                        errorBuilder: (c, e, s) => const Icon(
                          Icons.menu_book,
                          size: 50,
                          color: Colors.grey,
                        ),
                      ),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _pickCover,
                icon: const Icon(Icons.photo_library),
                label: const Text('选择封面'),
              ),
              if (_cover.isNotEmpty) ...[
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => setState(() => _cover = ''),
                  icon: const Icon(Icons.clear, color: Colors.red),
                  tooltip: '移除封面',
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
