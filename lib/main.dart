import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cross_file/cross_file.dart';
import 'package:docx_creator/docx_creator.dart';
import 'package:excel_plus/excel_plus.dart' as ex;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:tesseract_ocr/tesseract_ocr.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  runApp(const SmartScannerApp());
}

class SmartScannerApp extends StatelessWidget {
  const SmartScannerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'اسکنر هوشمند',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2563EB)),
        useMaterial3: true,
      ),
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const HomeScreen(),
    );
  }
}

class ContactItem {
  String id;
  String name;
  String phone;
  String note;
  String date;

  ContactItem({
    required this.id,
    required this.name,
    required this.phone,
    required this.note,
    required this.date,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'note': note,
        'date': date,
      };

  factory ContactItem.fromJson(Map<String, dynamic> json) => ContactItem(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        phone: json['phone']?.toString() ?? '',
        note: json['note']?.toString() ?? '',
        date: json['date']?.toString() ?? '',
      );
}

enum ScanMode { auto, contacts, notes, translate }

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _tabIndex = 0;
  ScanMode _mode = ScanMode.auto;

  bool _useOffline = false;
  bool _offlinePageIsPersian = false;
  bool _lastResultWasOffline = false;

  bool _hasEnModel = false;
  bool _hasFaModel = false;
  bool _downloadingModels = false;

  String _apiKey = '';
  final TextEditingController _apiController = TextEditingController();
  bool _obscureKey = true;

  Uint8List? _selectedImageBytes;
  bool _isLoading = false;
  String _loadingLabel = 'در حال پردازش...';

  String? _detectedType;
  String _summaryTitle = '';
  List<ContactItem> _draftContacts = [];
  final TextEditingController _extractedCtrl = TextEditingController();
  final TextEditingController _translatedCtrl = TextEditingController();
  final TextEditingController _quickTextCtrl = TextEditingController();

  List<ContactItem> _contacts = [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadData();
    _checkOfflineModels();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getString('gemini_api_key') ?? '';
    final offlinePref = prefs.getBool('use_offline_mode') ?? false;
    final rawContacts = prefs.getString('saved_contacts_v1') ?? '[]';
    final List decoded = jsonDecode(rawContacts);
    setState(() {
      _apiKey = key;
      _apiController.text = key;
      _useOffline = offlinePref;
      _contacts = decoded.map((e) => ContactItem.fromJson(e)).toList();
    });
  }

  Future<void> _checkOfflineModels() async {
    try {
      final manager = OnDeviceTranslatorModelManager();
      final en = await manager.isModelDownloaded(TranslateLanguage.english.bcpCode);
      final fa = await manager.isModelDownloaded(TranslateLanguage.persian.bcpCode);
      if (mounted) {
        setState(() {
          _hasEnModel = en;
          _hasFaModel = fa;
        });
      }
    } catch (_) {}
  }

  Future<void> _downloadOfflineModels() async {
    setState(() => _downloadingModels = true);
    try {
      final manager = OnDeviceTranslatorModelManager();
      await manager.downloadModel(TranslateLanguage.english.bcpCode);
      await manager.downloadModel(TranslateLanguage.persian.bcpCode);
      await _checkOfflineModels();
      _showSnack('✅ مدل‌های ترجمه آفلاین فارسی و انگلیسی دانلود شدند!');
    } catch (e) {
      _showSnack('❌ خطا در دانلود مدل‌ها (اتصال اینترنت را چک کنید): $e');
    } finally {
      if (mounted) setState(() => _downloadingModels = false);
    }
  }

  Future<void> _saveContactsStorage() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'saved_contacts_v1',
      jsonEncode(_contacts.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _saveApiKey() async {
    final val = _apiController.text.trim();
    if (val.isEmpty) {
      _showSnack('لطفاً کلید API را وارد کنید.');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_api_key', val);
    setState(() => _apiKey = val);
    _showSnack('کلید API ذخیره شد!');
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _showOfflineReviewAlert() async {
    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 44),
        title: const Text('نیاز به بازبینی (حالت آفلاین)'),
        content: const Text(
          'این متن یا شماره‌ها با نسخه آفلاین استخراج شده‌اند و ممکن است (به‌خصوص در دست‌خط) غلط داشته باشند.\n\nلطفاً قبل از تبدیل به اکسل یا Word، اطلاعات را بررسی و ویرایش کنید.',
          style: TextStyle(height: 1.6),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('متوجه شدم، بررسی می‌کنم'),
          ),
        ],
      ),
    );
  }

  String _normalizeDigits(String input) {
    const fa = '۰۱۲۳۴۵۶۷۸۹';
    const ar = '٠١٢٣٤٥٦٧٨٩';
    var out = input;
    for (int i = 0; i < 10; i++) {
      out = out.replaceAll(fa[i], '$i').replaceAll(ar[i], '$i');
    }
    return out;
  }

  String _todayString() {
    final now = DateTime.now();
    return '${now.year}/${now.month.toString().padLeft(2, '0')}/${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? file = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      setState(() {
        _selectedImageBytes = bytes;
        _detectedType = null;
        _lastResultWasOffline = false;
      });
    } catch (e) {
      _showSnack('خطا در انتخاب عکس: $e');
    }
  }

  Future<String> _runOfflineOcr(Uint8List imageBytes, {required bool usePersian}) async {
    final dir = await getTemporaryDirectory();
    final tempFile = File('${dir.path}/ocr_temp.jpg');
    await tempFile.writeAsBytes(imageBytes, flush: true);

    if (usePersian) {
      final config = OCRConfig(
        language: 'fas',
        engine: OCREngine.tesseract,
      );
      return await TesseractOcr.extractText(tempFile.path, config: config);
    } else {
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
      try {
        final recognized = await recognizer.processImage(inputImage);
        return recognized.text;
      } finally {
        await recognizer.close();
      }
    }
  }

  Future<String> _runOfflineTranslate(String text) async {
    if (!_hasEnModel || !_hasFaModel) {
      throw Exception('ابتدا مدل‌های ترجمه آفلاین را در تب تنظیمات دانلود کنید.');
    }
    final isPersian = RegExp(r'[\u0600-\u06FF]').hasMatch(text);
    final translator = OnDeviceTranslator(
      sourceLanguage: isPersian ? TranslateLanguage.persian : TranslateLanguage.english,
      targetLanguage: isPersian ? TranslateLanguage.english : TranslateLanguage.persian,
    );
    try {
      return await translator.translateText(text);
    } finally {
      await translator.close();
    }
  }

  List<ContactItem> _extractOfflineContacts(String text) {
    final lines = text.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    final results = <ContactItem>[];
    final phoneRegex = RegExp(r'(\+?\d[\d\s\-]{6,15}\d)');

    for (int i = 0; i < lines.length; i++) {
      final lineNorm = _normalizeDigits(lines[i]);
      final matches = phoneRegex.allMatches(lineNorm);
      for (final m in matches) {
        final rawPhone = m.group(0) ?? '';
        final digitsOnly = rawPhone.replaceAll(RegExp(r'[\s\-]'), '');
        if (digitsOnly.replaceAll('+', '').length < 7) continue;

        String nameCandidate = lineNorm.replaceAll(rawPhone, '').replaceAll(RegExp(r'[:\-–]'), ' ').trim();
        if (nameCandidate.isEmpty && i > 0) {
          final prev = _normalizeDigits(lines[i - 1]);
          if (!phoneRegex.hasMatch(prev)) {
            nameCandidate = lines[i - 1];
          }
        }
        results.add(ContactItem(
          id: '${DateTime.now().microsecondsSinceEpoch}_${results.length}',
          name: nameCandidate.isEmpty ? 'مخاطب جدید' : nameCandidate,
          phone: digitsOnly,
          note: '',
          date: _todayString(),
        ));
      }
    }
    return results;
  }

  Future<void> _processImage() async {
    if (_selectedImageBytes == null) {
      _showSnack('ابتدا یک عکس بگیرید یا انتخاب کنید.');
      return;
    }

    if (_useOffline) {
      await _processImageOffline();
    } else {
      await _processImageOnline();
    }
  }

  Future<void> _processImageOffline() async {
    setState(() {
      _isLoading = true;
      _loadingLabel = 'در حال پردازش آفلاین روی گوشی...';
    });

    try {
      String text = await _runOfflineOcr(
        _selectedImageBytes!,
        usePersian: _offlinePageIsPersian && _mode != ScanMode.contacts,
      );

      if (text.trim().isEmpty && !_offlinePageIsPersian && _mode != ScanMode.contacts) {
        text = await _runOfflineOcr(_selectedImageBytes!, usePersian: true);
      }

      if (text.trim().isEmpty) {
        throw Exception('متنی در عکس پیدا نشد. نور را بیشتر و عکس را واضح‌تر بگیرید.');
      }

      if (_mode == ScanMode.contacts) {
        final found = _extractOfflineContacts(text);
        setState(() {
          _lastResultWasOffline = true;
          _detectedType = 'contacts';
          _summaryTitle = 'استخراج آفلاین شماره‌ها';
          _extractedCtrl.text = text;
          _draftContacts = found.isNotEmpty
              ? found
              : [
                  ContactItem(
                    id: DateTime.now().microsecondsSinceEpoch.toString(),
                    name: '',
                    phone: '',
                    note: text,
                    date: _todayString(),
                  )
                ];
        });
      } else if (_mode == ScanMode.translate) {
        setState(() => _loadingLabel = 'در حال ترجمه آفلاین...');
        final translated = await _runOfflineTranslate(text);
        setState(() {
          _lastResultWasOffline = true;
          _detectedType = 'translation';
          _summaryTitle = 'ترجمه آفلاین (بدون اینترنت)';
          _extractedCtrl.text = text;
          _translatedCtrl.text = translated;
        });
      } else if (_mode == ScanMode.notes) {
        setState(() {
          _lastResultWasOffline = true;
          _detectedType = 'notes';
          _summaryTitle = 'متن استخراج‌شده (آفلاین)';
          _extractedCtrl.text = text;
        });
      } else {
        final foundContacts = _extractOfflineContacts(text);
        if (foundContacts.isNotEmpty && text.split('\n').length <= foundContacts.length * 3) {
          setState(() {
            _lastResultWasOffline = true;
            _detectedType = 'contacts';
            _summaryTitle = 'شماره تلفن (آفلاین)';
            _extractedCtrl.text = text;
            _draftContacts = foundContacts;
          });
        } else if (!RegExp(r'[\u0600-\u06FF]').hasMatch(text) && _hasEnModel && _hasFaModel) {
          setState(() => _loadingLabel = 'در حال ترجمه آفلاین صفحه انگلیسی...');
          final translated = await _runOfflineTranslate(text);
          setState(() {
            _lastResultWasOffline = true;
            _detectedType = 'translation';
            _summaryTitle = 'ترجمه آفلاین صفحه';
            _extractedCtrl.text = text;
            _translatedCtrl.text = translated;
          });
        } else {
          setState(() {
            _lastResultWasOffline = true;
            _detectedType = 'notes';
            _summaryTitle = 'متن استخراج‌شده (آفلاین)';
            _extractedCtrl.text = text;
          });
        }
      }

      if (mounted) {
        setState(() => _isLoading = false);
        await _showOfflineReviewAlert();
      }
    } catch (e) {
      _showSnack('❌ $e');
    } finally {
      if (mounted && _isLoading) setState(() => _isLoading = false);
    }
  }

  Future<void> _processImageOnline() async {
    if (_apiKey.isEmpty) {
      _showSnack('کلید API وارد نشده! می‌توانید از حالت آفلاین استفاده کنید یا در تنظیمات کلید را وارد کنید.');
      return;
    }

    setState(() {
      _isLoading = true;
      _loadingLabel = 'در حال پردازش با هوش مصنوعی جمنای...';
    });

    String modePrompt;
    switch (_mode) {
      case ScanMode.auto:
        modePrompt = '''
تصویر را بررسی کن و تشخیص بده کدام دسته است:
1. اگر شامل یک یا چند شماره تلفن دست‌نویس یا کارت ویزیت است -> detected_type = "contacts"
2. اگر صفحه کتاب، مقاله یا متن انگلیسی است -> detected_type = "translation" و به فارسی روان ترجمه کن.
3. اگر جزوه یا دست‌خط فارسی است -> detected_type = "notes" و متن را مرتب تایپ کن.
''';
        break;
      case ScanMode.contacts:
        modePrompt =
            'حتماً detected_type را "contacts" بگذار و نام‌ها، شماره تلفن‌ها (با ارقام انگلیسی 0-9) و توضیحات را استخراج کن.';
        break;
      case ScanMode.notes:
        modePrompt =
            'حتماً detected_type را "notes" بگذار. کل متن دست‌نویس یا چاپی را دقیق و مرتب تایپ کن و تیترها را با # مشخص کن.';
        break;
      case ScanMode.translate:
        modePrompt =
            'حتماً detected_type را "translation" بگذار. متن کامل را استخراج کن (extracted_text). اگر انگلیسی است به فارسی روان، و اگر فارسی است به انگلیسی طبیعی ترجمه کن (translated_text).';
        break;
    }

    final fullPrompt = '''
شما یک دستیار دقیق OCR و مترجم فارسی-انگلیسی هستید.
$modePrompt

خروجی را فقط به شکل JSON معتبر با این ساختار برگردان:
{
  "detected_type": "contacts" | "notes" | "translation",
  "summary_title": "عنوان کوتاه فارسی",
  "contacts": [
    { "name": "نام", "phone": "شماره با ارقام انگلیسی", "note": "توضیح" }
  ],
  "extracted_text": "متن کامل استخراج شده",
  "translated_text": "متن ترجمه شده"
}
''';

    try {
      final res = await http.post(
        Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/gemini-4-hydrogen:generateContent'),
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': _apiKey,
        },
        body: jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': fullPrompt},
                {
                  'inline_data': {
                    'mime_type': 'image/jpeg',
                    'data': base64Encode(_selectedImageBytes!),
                  }
                }
              ]
            }
          ],
          'generationConfig': {
            'responseMimeType': 'application/json',
            'thinkingConfig': {'thinkingLevel': 'low'}
          }
        }),
      );

      final data = jsonDecode(res.body);
      if (res.statusCode != 200) {
        throw Exception(data['error']?['message'] ?? 'خطای سرور جمنای');
      }

      String rawText =
          data['candidates']?[0]?['content']?['parts']?[0]?['text'] ?? '';
      rawText = rawText.replaceAll(RegExp(r'```json|```'), '').trim();
      final parsed = jsonDecode(rawText) as Map<String, dynamic>;

      final dtype = parsed['detected_type']?.toString() ?? 'notes';
      final List rawList = (parsed['contacts'] as List?) ?? [];

      setState(() {
        _lastResultWasOffline = false;
        _detectedType = dtype;
        _summaryTitle = parsed['summary_title']?.toString() ?? 'نتیجه اسکن';
        _extractedCtrl.text = parsed['extracted_text']?.toString() ?? '';
        _translatedCtrl.text = parsed['translated_text']?.toString() ?? '';
        _draftContacts = rawList
            .map((e) => ContactItem(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  name: e['name']?.toString() ?? 'بدون نام',
                  phone: _normalizeDigits(e['phone']?.toString() ?? ''),
                  note: e['note']?.toString() ?? '',
                  date: _todayString(),
                ))
            .toList();
        if (dtype == 'contacts' && _draftContacts.isEmpty) {
          _draftContacts.add(ContactItem(
            id: DateTime.now().microsecondsSinceEpoch.toString(),
            name: '',
            phone: '',
            note: _extractedCtrl.text,
            date: _todayString(),
          ));
        }
      });
    } catch (e) {
      _showSnack('خطا در حالت آنلاین: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _translateTextSmart(String text) async {
    if (text.trim().isEmpty) return;
    final usingOffline = _useOffline || _apiKey.isEmpty;
    setState(() {
      _isLoading = true;
      _loadingLabel = usingOffline ? 'در حال ترجمه آفلاین...' : 'در حال ترجمه...';
    });
    try {
      String translated;
      if (usingOffline) {
        translated = await _runOfflineTranslate(text);
      } else {
        final res = await http.post(
          Uri.parse(
              'https://generativelanguage.googleapis.com/v1beta/models/gemini-4-hydrogen:generateContent'),
          headers: {
            'Content-Type': 'application/json',
            'x-goog-api-key': _apiKey,
          },
          body: jsonEncode({
            'contents': [
              {
                'parts': [
                  {
                    'text':
                        'اگر متن زیر انگلیسی است به فارسی روان و اگر فارسی است به انگلیسی ترجمه کن. فقط ترجمه را برگردان:\n\n$text'
                  }
                ]
              }
            ],
            'generationConfig': {
              'thinkingConfig': {'thinkingLevel': 'low'}
            }
          }),
        );
        final data = jsonDecode(res.body);
        translated = (data['candidates']?[0]?['content']?['parts']?[0]?['text'] ?? '').toString().trim();
      }
      setState(() {
        _lastResultWasOffline = usingOffline;
        _detectedType = 'translation';
        _summaryTitle = usingOffline ? 'ترجمه آفلاین' : 'ترجمه متن';
        _extractedCtrl.text = text;
        _translatedCtrl.text = translated;
      });
    } catch (e) {
      _showSnack('خطا در ترجمه: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<bool> _saveDraftContacts() async {
    int added = 0;
    for (final c in _draftContacts) {
      final cleanPhone = _normalizeDigits(c.phone.trim());
      if (cleanPhone.isNotEmpty) {
        _contacts.insert(
          0,
          ContactItem(
            id: '${DateTime.now().microsecondsSinceEpoch}_$added',
            name: c.name.trim().isEmpty ? 'بدون نام' : c.name.trim(),
            phone: cleanPhone,
            note: c.note.trim(),
            date: _todayString(),
          ),
        );
        added++;
      }
    }
    if (added == 0) {
      _showSnack('شماره معتبری وارد نشده است.');
      return false;
    }
    await _saveContactsStorage();
    setState(() {});
    _showSnack('$added مخاطب در دفترچه تلفن ذخیره شد!');
    return true;
  }

  Future<void> _exportWord(String text, String prefix, {bool saveToDisk = false}) async {
    if (text.trim().isEmpty) {
      _showSnack('متنی برای خروجی وجود ندارد.');
      return;
    }
    try {
      final builder = DocxDocumentBuilder();
      for (final rawLine in text.split('\n')) {
        final line = rawLine.trim();
        if (line.isEmpty) continue;
        final isRtl = RegExp(r'[\u0600-\u06FF]').hasMatch(line);
        if (line.startsWith('#')) {
          builder.h2(line.replaceFirst(RegExp(r'^#+\s*'), ''));
        } else {
          builder.p(line, align: isRtl ? DocxAlign.right : DocxAlign.left);
        }
      }
      final doc = builder.build();
      final bytes = await DocxExporter().exportToBytes(doc);
      final fileName = '${prefix}_${DateTime.now().millisecondsSinceEpoch}.docx';
      await _deliverFile(Uint8List.fromList(bytes), fileName, saveToDisk: saveToDisk);
    } catch (e) {
      _showSnack('خطا در ساخت فایل Word: $e');
    }
  }

  Future<void> _exportNewExcel({bool saveToDisk = false}) async {
    if (_contacts.isEmpty) {
      _showSnack('دفترچه تلفن خالی است.');
      return;
    }
    final workbook = ex.Excel.createExcel();
    final sheetName = workbook.getDefaultSheet() ?? 'Sheet1';
    final sheet = workbook[sheetName];

    sheet.appendRow([
      ex.TextCellValue('نام'),
      ex.TextCellValue('شماره تلفن'),
      ex.TextCellValue('توضیحات'),
      ex.TextCellValue('تاریخ ثبت'),
    ]);

    for (final c in _contacts) {
      sheet.appendRow([
        ex.TextCellValue(c.name),
        ex.TextCellValue(c.phone),
        ex.TextCellValue(c.note),
        ex.TextCellValue(c.date),
      ]);
    }

    final bytes = workbook.save();
    if (bytes == null) return;
    await _deliverFile(
      Uint8List.fromList(bytes),
      'Daftarche_Telefon.xlsx',
      saveToDisk: saveToDisk,
    );
  }

  String _cellToText(ex.CellValue? val) {
    if (val == null) return '';
    if (val is ex.TextCellValue) return val.value.text ?? '';
    if (val is ex.IntCellValue) return val.value.toString();
    if (val is ex.DoubleCellValue) return val.value.toString();
    return val.toString();
  }

  Future<void> _appendToExistingExcel() async {
    if (_contacts.isEmpty) {
      _showSnack('دفترچه تلفن برنامه فعلاً خالی است.');
      return;
    }
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
      );
      if (files.isEmpty) return;

      final picked = files.first;
      final fileBytes = picked.path != null
          ? await File(picked.path!).readAsBytes()
          : await picked.readAsBytes();

      final workbook = ex.Excel.decodeBytes(fileBytes);
      final sheetName = workbook.tables.keys.first;
      final sheet = workbook[sheetName];

      final existingPhones = <String>{};
      for (final row in sheet.rows) {
        for (final cell in row) {
          final txt = _normalizeDigits(_cellToText(cell?.value).trim());
          if (RegExp(r'\d{5,}').hasMatch(txt)) {
            existingPhones.add(txt);
          }
        }
      }

      int addedCount = 0;
      for (final c in _contacts) {
        if (!existingPhones.contains(c.phone)) {
          sheet.appendRow([
            ex.TextCellValue(c.name),
            ex.TextCellValue(c.phone),
            ex.TextCellValue(c.note),
            ex.TextCellValue(c.date),
          ]);
          existingPhones.add(c.phone);
          addedCount++;
        }
      }

      final outBytes = workbook.save();
      if (outBytes == null) return;

      await _deliverFile(
        Uint8List.fromList(outBytes),
        'Updated_${picked.name}',
        saveToDisk: true,
      );
      _showSnack('$addedCount شماره جدید به فایل اکسل اضافه شد!');
    } catch (e) {
      _showSnack('خطا در خواندن یا ویرایش اکسل: $e');
    }
  }

  Future<void> _deliverFile(
    Uint8List bytes,
    String fileName, {
    required bool saveToDisk,
  }) async {
    if (saveToDisk) {
      await FilePicker.saveFile(fileName: fileName, bytes: bytes);
      _showSnack('فایل آماده ذخیره شد: $fileName');
    } else {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$fileName');
      await f.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(files: [XFile(f.path)], text: fileName),
      );
    }
  }

  Future<void> _addManualContactDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('افزودن مخاطب جدید'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'نام')),
            TextField(
              controller: phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'شماره تلفن'),
            ),
            TextField(controller: noteCtrl, decoration: const InputDecoration(labelText: 'توضیحات')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('لغو')),
          ElevatedButton(
            onPressed: () async {
              final ph = _normalizeDigits(phoneCtrl.text.trim());
              if (ph.isEmpty) return;
              _contacts.insert(
                0,
                ContactItem(
                  id: DateTime.now().microsecondsSinceEpoch.toString(),
                  name: nameCtrl.text.trim().isEmpty ? 'بدون نام' : nameCtrl.text.trim(),
                  phone: ph,
                  note: noteCtrl.text.trim(),
                  date: _todayString(),
                ),
              );
              await _saveContactsStorage();
              if (mounted) {
                setState(() {});
                Navigator.pop(ctx);
              }
            },
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      _buildScanTab(),
      _buildContactsTab(),
      _buildSettingsTab(),
    ];

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF2563EB),
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text('دستیار هوشمند کاغذ و جزوه', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
      body: pages[_tabIndex],
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (i) => setState(() => _tabIndex = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.camera_alt), label: 'اسکن و ترجمه'),
          NavigationDestination(icon: Icon(Icons.contacts), label: 'دفترچه و اکسل'),
          NavigationDestination(icon: Icon(Icons.settings), label: 'تنظیمات'),
        ],
      ),
    );
  }

  Widget _buildScanTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          color: _useOffline ? Colors.green.shade50 : Colors.blue.shade50,
          child: SwitchListTile(
            title: Text(
              _useOffline ? '📴 حالت آفلاین (بدون اینترنت)' : '☁️ حالت آنلاین (هوش مصنوعی جمنای)',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            subtitle: Text(
              _useOffline
                  ? 'خروجی آفلاین نیاز به بازبینی و ویرایش قبل از ذخیره دارد'
                  : 'بهترین دقت برای دست‌خط فارسی و جزوه کلاسی',
              style: const TextStyle(fontSize: 12),
            ),
            value: _useOffline,
            onChanged: (v) async {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('use_offline_mode', v);
              setState(() => _useOffline = v);
            },
          ),
        ),

        if (_useOffline && (!_hasEnModel || !_hasFaModel))
          Card(
            color: Colors.amber.shade50,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('برای ترجمه بدون اینترنت، یک‌بار مدل زبان فارسی و انگلیسی (~۶۰ مگابایت) را دانلود کنید:'),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    onPressed: _downloadingModels ? null : _downloadOfflineModels,
                    icon: const Icon(Icons.download),
                    label: Text(_downloadingModels ? 'در حال دانلود...' : 'دانلود پکیج ترجمه آفلاین'),
                  ),
                ],
              ),
            ),
          ),

        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('۱. نوع عملیات را انتخاب کنید:', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _modeChip(ScanMode.auto, '🤖 تشخیص خودکار'),
                    _modeChip(ScanMode.contacts, '📞 تلفن ← اکسل'),
                    _modeChip(ScanMode.notes, '📝 جزوه ← Word'),
                    _modeChip(ScanMode.translate, '🌐 ترجمه کتاب'),
                  ],
                ),
                if (_useOffline && _mode != ScanMode.contacts) ...[
                  const SizedBox(height: 12),
                  const Text('زبان متنِ داخل عکس (حالت آفلاین):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('انگلیسی (سریع)'),
                          selected: !_offlinePageIsPersian,
                          onSelected: (_) => setState(() => _offlinePageIsPersian = false),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('فارسی چاپی'),
                          selected: _offlinePageIsPersian,
                          onSelected: (_) => setState(() => _offlinePageIsPersian = true),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                const Text('۲. عکس بگیرید یا انتخاب کنید:', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _pickImage(ImageSource.camera),
                        icon: const Icon(Icons.camera_alt),
                        label: const Text('دوربین'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _pickImage(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library),
                        label: const Text('گالری'),
                      ),
                    ),
                  ],
                ),
                if (_selectedImageBytes != null) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.memory(_selectedImageBytes!, height: 210, fit: BoxFit.contain),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _isLoading ? null : _processImage,
                    icon: const Icon(Icons.auto_awesome),
                    label: Text(_isLoading ? _loadingLabel : 'پردازش عکس'),
                  ),
                ],
                if (_isLoading)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 8),
                        Text(_loadingLabel, style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),

        if (_detectedType != null) _buildResultCard(),

        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('🌐 ترجمه فوری متن (انگلیسی ↔ فارسی)', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                TextField(
                  controller: _quickTextCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    hintText: 'متن انگلیسی یا فارسی را اینجا بنویس یا Paste کن...',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _isLoading ? null : () => _translateTextSmart(_quickTextCtrl.text),
                  icon: const Icon(Icons.translate),
                  label: Text(_useOffline ? 'ترجمه آفلاین (بدون اینترنت)' : 'ترجمه هوشمند'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _modeChip(ScanMode mode, String label) {
    final selected = _mode == mode;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() => _mode = mode),
    );
  }

  Widget _buildResultCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_lastResultWasOffline)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  border: Border.all(color: Colors.orange.shade400),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: Colors.orange),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'حالت آفلاین: لطفاً قبل از تبدیل به اکسل یا Word، متن و شماره‌ها را بررسی و ویرایش کنید.',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.deepOrange),
                      ),
                    ),
                  ],
                ),
              ),
            Text(_summaryTitle, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const Divider(),
            if (_detectedType == 'contacts') ...[
              if (_extractedCtrl.text.trim().isNotEmpty)
                ExpansionTile(
                  title: const Text('مشاهده متن خام خوانده‌شده از عکس', style: TextStyle(fontSize: 13)),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SelectableText(_extractedCtrl.text),
                    ),
                  ],
                ),
              ..._draftContacts.asMap().entries.map((entry) {
                final idx = entry.key;
                final c = entry.value;
                return Container(
                  key: ValueKey(c.id),
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('مخاطب ${idx + 1}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                            onPressed: () => setState(() => _draftContacts.removeAt(idx)),
                          ),
                        ],
                      ),
                      TextFormField(
                        initialValue: c.name,
                        decoration: const InputDecoration(labelText: 'نام'),
                        onChanged: (v) => c.name = v,
                      ),
                      TextFormField(
                        initialValue: c.phone,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(labelText: 'شماره تلفن'),
                        onChanged: (v) => c.phone = v,
                      ),
                      TextFormField(
                        initialValue: c.note,
                        decoration: const InputDecoration(labelText: 'توضیحات'),
                        onChanged: (v) => c.note = v,
                      ),
                    ],
                  ),
                );
              }),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    _draftContacts.add(ContactItem(
                      id: DateTime.now().microsecondsSinceEpoch.toString(),
                      name: '',
                      phone: '',
                      note: '',
                      date: _todayString(),
                    ));
                  });
                },
                icon: const Icon(Icons.add),
                label: const Text('افزودن ردیف شماره'),
              ),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _saveDraftContacts,
                      child: const Text('💾 ذخیره در دفترچه'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () async {
                        if (await _saveDraftContacts()) {
                          await _exportNewExcel(saveToDisk: true);
                        }
                      },
                      child: const Text('📊 ذخیره + اکسل'),
                    ),
                  ),
                ],
              ),
            ] else if (_detectedType == 'translation') ...[
              const Text('متن اصلی (قابل ویرایش):', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              TextField(controller: _extractedCtrl, maxLines: 4, decoration: const InputDecoration(border: OutlineInputBorder())),
              const SizedBox(height: 12),
              const Text('ترجمه (قابل ویرایش):', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              TextField(controller: _translatedCtrl, maxLines: 6, decoration: const InputDecoration(border: OutlineInputBorder())),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _exportWord(_translatedCtrl.text, 'Tarjomeh', saveToDisk: true),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('ذخیره Word'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _exportWord(_translatedCtrl.text, 'Tarjomeh', saveToDisk: false),
                    icon: const Icon(Icons.share),
                    label: const Text('اشتراک Word'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _translatedCtrl.text));
                      _showSnack('ترجمه کپی شد!');
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('کپی'),
                  ),
                ],
              )
            ] else ...[
              const Text('متن استخراج‌شده (قابل ویرایش):', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              TextField(controller: _extractedCtrl, maxLines: 8, decoration: const InputDecoration(border: OutlineInputBorder())),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: () => _exportWord(_extractedCtrl.text, 'Jozveh', saveToDisk: true),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('ذخیره Word'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _exportWord(_extractedCtrl.text, 'Jozveh', saveToDisk: false),
                    icon: const Icon(Icons.share),
                    label: const Text('اشتراک Word'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _translateTextSmart(_extractedCtrl.text),
                    icon: const Icon(Icons.translate),
                    label: const Text('ترجمه این متن'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _extractedCtrl.text));
                      _showSnack('متن کپی شد!');
                    },
                    icon: const Icon(Icons.copy),
                    label: const Text('کپی'),
                  ),
                ],
              )
            ]
          ],
        ),
      ),
    );
  }

  Widget _buildContactsTab() {
    final filtered = _contacts.where((c) {
      final q = _searchQuery.toLowerCase();
      return c.name.toLowerCase().contains(q) ||
          c.phone.contains(q) ||
          c.note.toLowerCase().contains(q);
    }).toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('📊 خروجی و اتصال به اکسل (.xlsx)', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () => _exportNewExcel(saveToDisk: true),
                        icon: const Icon(Icons.download),
                        label: const Text('ذخیره اکسل جدید'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _exportNewExcel(saveToDisk: false),
                        icon: const Icon(Icons.share),
                        label: const Text('اشتراک اکسل'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ElevatedButton.icon(
                  onPressed: _appendToExistingExcel,
                  icon: const Icon(Icons.attach_file),
                  label: const Text('افزودن شماره‌ها به فایل اکسل قبلی من'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('📒 دفترچه تلفن (${_contacts.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            TextButton.icon(
              onPressed: _addManualContactDialog,
              icon: const Icon(Icons.person_add),
              label: const Text('افزودن دستی'),
            ),
          ],
        ),
        TextField(
          decoration: const InputDecoration(
            hintText: '🔍 جستجو نام یا شماره...',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (v) => setState(() => _searchQuery = v),
        ),
        const SizedBox(height: 10),
        if (filtered.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('مخاطبی ثبت نشده است.')),
          )
        else
          ...filtered.map((c) => Card(
                child: ListTile(
                  title: Text(c.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${c.phone}\n${c.note} ${c.date.isNotEmpty ? '• ${c.date}' : ''}'),
                  isThreeLine: true,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.call, color: Colors.green),
                        onPressed: () => launchUrl(Uri(scheme: 'tel', path: c.phone)),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        onPressed: () async {
                          _contacts.removeWhere((item) => item.id == c.id);
                          await _saveContactsStorage();
                          setState(() {});
                        },
                      ),
                    ],
                  ),
                ),
              )),
      ],
    );
  }

  Widget _buildSettingsTab() {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('📴 پکیج ترجمه آفلاین (بدون اینترنت)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 8),
                Text(
                  (_hasEnModel && _hasFaModel)
                      ? '✅ مدل‌های فارسی و انگلیسی دانلود شده‌اند و ترجمه بدون اینترنت آماده است.'
                      : '⬇️ یک بار با اینترنت این دو مدل (~۶۰ مگابایت) را دانلود کنید تا همیشه بدون اینترنت ترجمه کنید.',
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _downloadingModels ? null : _downloadOfflineModels,
                  icon: const Icon(Icons.download),
                  label: Text(_downloadingModels
                      ? 'در حال دانلود مدل‌های فارسی و انگلیسی...'
                      : (_hasEnModel && _hasFaModel ? 'بررسی / بروزرسانی مدل‌های آفلاین' : 'دانلود مدل ترجمه فارسی و انگلیسی')),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('🔑 کلید هوش مصنوعی آنلاین (Gemini API)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 8),
                const Text(
                  'برای خواندن دست‌خط فارسی جزوه‌ها در حالت آنلاین:\n۱. وارد aistudio.google.com شوید.\n۲. روی Get API Key و Create API key بزنید.\n۳. کلید را اینجا ذخیره کنید:',
                  style: TextStyle(height: 1.6),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _apiController,
                  obscureText: _obscureKey,
                  decoration: InputDecoration(
                    labelText: 'کلید API (AIza...)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureKey ? Icons.visibility : Icons.visibility_off),
                      onPressed: () => setState(() => _obscureKey = !_obscureKey),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                FilledButton.icon(
                  onPressed: _saveApiKey,
                  icon: const Icon(Icons.save),
                  label: const Text('ذخیره کلید'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
