import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../security/secure_store.dart';

/// Languages the app can show. Only the main screens are translated so far;
/// any text without a translation stays in English (never blank).
enum AppLanguage {
  en('en', 'English', 'English'),
  hi('hi', 'हिन्दी', 'Hindi'),
  ta('ta', 'தமிழ்', 'Tamil');

  final String code;
  final String nativeName;
  final String englishName;
  const AppLanguage(this.code, this.nativeName, this.englishName);

  Locale get locale => Locale(code, 'IN');

  static AppLanguage fromCode(String? c) =>
      AppLanguage.values.firstWhere((l) => l.code == c, orElse: () => AppLanguage.en);
}

const _kLanguageKey = 'app_language';

/// Current language. Loads the saved choice on start; English until it loads.
class LanguageNotifier extends StateNotifier<AppLanguage> {
  LanguageNotifier() : super(AppLanguage.en) {
    _load();
  }

  Future<void> _load() async {
    try {
      final saved = await SecureStore.read(_kLanguageKey);
      if (saved != null) state = AppLanguage.fromCode(saved);
    } catch (_) {/* keep English */}
  }

  Future<void> set(AppLanguage l) async {
    state = l;
    try {
      await SecureStore.write(_kLanguageKey, l.code);
    } catch (_) {/* choice still applies for this session */}
  }
}

final languageProvider = StateNotifierProvider<LanguageNotifier, AppLanguage>((_) => LanguageNotifier());

/// Translate [en] for [lang]. Unknown text comes back unchanged.
String tr(AppLanguage lang, String en) {
  if (lang == AppLanguage.en) return en;
  final table = lang == AppLanguage.hi ? kHindi : kTamil;
  return table[en] ?? en;
}

/// Hindi. Wording should be reviewed by a native speaker before release.
const Map<String, String> kHindi = {
  // Bottom tabs
  'Dashboard': 'डैशबोर्ड',
  'Transactions': 'लेन-देन',
  'Budget': 'बजट',
  'Reports': 'रिपोर्ट',
  'More': 'और',
  // More hub
  'More Hub': 'और विकल्प',
  'Close Active Month': 'चालू महीना बंद करें',
  'Month is Closed': 'महीना बंद है',
  'This month is locked and read-only.': 'यह महीना लॉक है और केवल देखने के लिए है।',
  'Perform rollover & calculate opening balance.': 'अगले महीने के लिए शेष आगे बढ़ाएँ।',
  'Protection': 'सुरक्षा',
  'Sinking funds & buffers': 'आपातकालीन और तय खर्च के फंड',
  'Saving Goals': 'बचत लक्ष्य',
  'Retirement & education': 'रिटायरमेंट और पढ़ाई',
  'Credit Cards': 'क्रेडिट कार्ड',
  'Net Worth': 'कुल संपत्ति',
  'Assets minus liabilities': 'संपत्ति घटा देनदारी',
  'Accounts': 'खाते',
  'Cash & bank tracking': 'नकद और बैंक का हिसाब',
  'Recurring': 'नियमित भुगतान',
  'Subscriptions': 'सब्सक्रिप्शन',
  'Reminders': 'रिमाइंडर',
  'Phone alerts for bills & dues': 'बिल और देय तारीख़ के फ़ोन अलर्ट',
  'Notifications': 'सूचनाएँ',
  'Alerts & overspends': 'अलर्ट और ज़्यादा खर्च',
  'Borrow & Lending': 'उधार लेना-देना',
  'Loans, receivables & money owed': 'लोन और बकाया रकम',
  'Planning': 'योजना',
  'Reserves & annual plan': 'रिज़र्व और सालाना योजना',
  'Settings': 'सेटिंग्स',
  'Profile, theme, backup': 'प्रोफ़ाइल, थीम, बैकअप',
  'Import CSV / Excel': 'CSV / Excel इम्पोर्ट',
  'Export & backup': 'एक्सपोर्ट और बैकअप',
  'Financial calendar': 'वित्तीय कैलेंडर',
  'Cash-flow forecast': 'नकदी प्रवाह का अनुमान',
  'App guide': 'ऐप गाइड',
  'Monthly PDF report': 'मासिक PDF रिपोर्ट',
  // Settings
  'Appearance': 'दिखावट',
  'Theme': 'थीम',
  'Create and share a report for any month': 'किसी भी महीने की रिपोर्ट',
  'Rent, salary, SIPs & bills': 'किराया, वेतन, SIP, बिल',
  'What repeats each month and renews soon': 'हर महीने दोहराने वाले भुगतान',
  'Bank statement (.csv or .xlsx) to transactions': 'बैंक स्टेटमेंट से लेन-देन',
  'Excel, PDF or CSV of your transactions, and a protected backup file': 'Excel, PDF, CSV और बैकअप',
  'Money alerts from your phone, ready to review': 'फ़ोन के पैसे अलर्ट, जाँचने के लिए',
  'Bank alerts (auto)': 'बैंक अलर्ट (अपने-आप)',
  'Cards & loans: when you\'ll be debt-free': 'कर्ज़ कब खत्म होगा',
  'Card bills, bills and EMIs on a calendar': 'बिल और EMI कैलेंडर पर',
  'See low-balance days before they happen': 'कम बैलेंस के दिन पहले देखें',
  'A one-minute tour of how CalBudget works': 'एक मिनट में ऐप की जानकारी',
  'Ask questions about your own numbers': 'अपने आँकड़ों के बारे में पूछें',
  'Plain-words insights from your own numbers': 'आसान शब्दों में जानकारी',
  'Ledgers & deltas': 'कार्ड का हिसाब',
  'Ask CalBudget': 'CalBudget से पूछें',
  'Explain this month': 'इस महीने की जानकारी',
  'Auto-categorise': 'अपने-आप श्रेणी',
  'Language': 'भाषा',
  'Money': 'पैसा',
  'Plan': 'योजना',
  'Add & import': 'जोड़ें और इम्पोर्ट',
  'Reports & tools': 'रिपोर्ट और टूल',
  'App': 'ऐप',
  'Search features': 'फ़ीचर खोजें',
  'No feature found': 'कोई फ़ीचर नहीं मिला',
  'Light': 'हल्का',
  'Dark': 'गहरा',
  'System default': 'सिस्टम डिफ़ॉल्ट',
};

/// Tamil. Wording should be reviewed by a native speaker before release.
const Map<String, String> kTamil = {
  // Bottom tabs
  'Dashboard': 'முகப்பு',
  'Transactions': 'பரிவர்த்தனை',
  'Budget': 'பட்ஜெட்',
  'Reports': 'அறிக்கைகள்',
  'More': 'மேலும்',
  // More hub
  'More Hub': 'மேலும் வசதிகள்',
  'Close Active Month': 'நடப்பு மாதத்தை முடி',
  'Month is Closed': 'மாதம் முடிக்கப்பட்டது',
  'This month is locked and read-only.': 'இந்த மாதம் பூட்டப்பட்டது; பார்க்க மட்டும்.',
  'Perform rollover & calculate opening balance.': 'அடுத்த மாதத்திற்கு இருப்பை எடுத்துச் செல்லவும்.',
  'Protection': 'பாதுகாப்பு',
  'Sinking funds & buffers': 'அவசர மற்றும் திட்டமிட்ட செலவு நிதி',
  'Saving Goals': 'சேமிப்பு இலக்குகள்',
  'Retirement & education': 'ஓய்வு மற்றும் கல்வி',
  'Credit Cards': 'கிரெடிட் கார்டுகள்',
  'Net Worth': 'நிகர மதிப்பு',
  'Assets minus liabilities': 'சொத்துகள் கழித்து கடன்கள்',
  'Accounts': 'கணக்குகள்',
  'Cash & bank tracking': 'பணம் மற்றும் வங்கி கணக்கு',
  'Recurring': 'தொடர் செலவுகள்',
  'Subscriptions': 'சந்தாக்கள்',
  'Reminders': 'நினைவூட்டல்கள்',
  'Phone alerts for bills & dues': 'கட்டண அறிவிப்புகள்',
  'Notifications': 'அறிவிப்புகள்',
  'Alerts & overspends': 'எச்சரிக்கைகள்',
  'Borrow & Lending': 'கடன் வாங்குதல் / கொடுத்தல்',
  'Loans, receivables & money owed': 'கடன்கள் & நிலுவை',
  'Planning': 'திட்டமிடல்',
  'Reserves & annual plan': 'இருப்பு & ஆண்டு திட்டம்',
  'Settings': 'அமைப்புகள்',
  'Profile, theme, backup': 'சுயவிவரம், தீம்',
  'Import CSV / Excel': 'CSV / Excel இறக்குமதி',
  'Export & backup': 'ஏற்றுமதி மற்றும் காப்புப்பிரதி',
  'Financial calendar': 'நிதி நாட்காட்டி',
  'Cash-flow forecast': 'பணப்புழக்க முன்கணிப்பு',
  'App guide': 'ஆப் வழிகாட்டி',
  'Monthly PDF report': 'மாதாந்திர PDF அறிக்கை',
  // Settings
  'Appearance': 'தோற்றம்',
  'Theme': 'தீம்',
  'Create and share a report for any month': 'எந்த மாத அறிக்கை',
  'Rent, salary, SIPs & bills': 'வாடகை, சம்பளம், SIP',
  'What repeats each month and renews soon': 'மாதம்தோறும் வரும் கட்டணங்கள்',
  'Bank statement (.csv or .xlsx) to transactions': 'வங்கி அறிக்கையிலிருந்து',
  'Excel, PDF or CSV of your transactions, and a protected backup file': 'Excel, PDF, CSV, காப்புப்பிரதி',
  'Money alerts from your phone, ready to review': 'போன் பண அறிவிப்புகள்',
  'Bank alerts (auto)': 'வங்கி அறிவிப்புகள் (தானாக)',
  'Cards & loans: when you\'ll be debt-free': 'கடன் எப்போது முடியும்',
  'Card bills, bills and EMIs on a calendar': 'பில், EMI நாட்காட்டியில்',
  'See low-balance days before they happen': 'குறைந்த இருப்பு நாட்கள்',
  'A one-minute tour of how CalBudget works': 'ஒரு நிமிட அறிமுகம்',
  'Ask questions about your own numbers': 'உங்கள் எண்கள் பற்றி கேளுங்கள்',
  'Plain-words insights from your own numbers': 'எளிய சொற்களில் விளக்கம்',
  'Ledgers & deltas': 'கார்டு கணக்கு',
  'Ask CalBudget': 'CalBudget-இடம் கேளுங்கள்',
  'Explain this month': 'இந்த மாத விளக்கம்',
  'Auto-categorise': 'தானாக வகைப்படுத்து',
  'Language': 'மொழி',
  'Money': 'பணம்',
  'Plan': 'திட்டம்',
  'Add & import': 'சேர் & இறக்குமதி',
  'Reports & tools': 'அறிக்கைகள் & கருவிகள்',
  'App': 'ஆப்',
  'Search features': 'வசதிகளைத் தேடு',
  'No feature found': 'எந்த வசதியும் கிடைக்கவில்லை',
  'Light': 'வெளிச்சம்',
  'Dark': 'இருண்ட',
  'System default': 'கணினி இயல்புநிலை',
};
