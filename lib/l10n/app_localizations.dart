import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_bg.dart';
import 'app_localizations_bn.dart';
import 'app_localizations_cs.dart';
import 'app_localizations_da.dart';
import 'app_localizations_de.dart';
import 'app_localizations_el.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_et.dart';
import 'app_localizations_fa.dart';
import 'app_localizations_fi.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_he.dart';
import 'app_localizations_hi.dart';
import 'app_localizations_hr.dart';
import 'app_localizations_hu.dart';
import 'app_localizations_id.dart';
import 'app_localizations_it.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_ko.dart';
import 'app_localizations_lt.dart';
import 'app_localizations_nl.dart';
import 'app_localizations_no.dart';
import 'app_localizations_pl.dart';
import 'app_localizations_pt.dart';
import 'app_localizations_ro.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_sk.dart';
import 'app_localizations_sl.dart';
import 'app_localizations_sv.dart';
import 'app_localizations_th.dart';
import 'app_localizations_tr.dart';
import 'app_localizations_vi.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('ar'),
    Locale('bg'),
    Locale('bn'),
    Locale('cs'),
    Locale('da'),
    Locale('de'),
    Locale('el'),
    Locale('en'),
    Locale('es'),
    Locale('et'),
    Locale('fa'),
    Locale('fi'),
    Locale('fr'),
    Locale('he'),
    Locale('hi'),
    Locale('hr'),
    Locale('hu'),
    Locale('id'),
    Locale('it'),
    Locale('ja'),
    Locale('ko'),
    Locale('lt'),
    Locale('nl'),
    Locale('no'),
    Locale('pl'),
    Locale('pt'),
    Locale('ro'),
    Locale('ru'),
    Locale('sk'),
    Locale('sl'),
    Locale('sv'),
    Locale('th'),
    Locale('tr'),
    Locale('vi'),
    Locale('zh')
  ];

  /// No description provided for @app_title.
  ///
  /// In en, this message translates to:
  /// **'Screen Translate'**
  String get app_title;

  /// Home screen title in the Lite edition: the app name plus "Lite" (keep "Lite" in Latin letters)
  ///
  /// In en, this message translates to:
  /// **'Screen Translator Lite'**
  String get app_title_lite;

  /// No description provided for @source_language.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get source_language;

  /// No description provided for @target_language.
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get target_language;

  /// No description provided for @stop_translation.
  ///
  /// In en, this message translates to:
  /// **'Stop Translation'**
  String get stop_translation;

  /// No description provided for @translate_screen.
  ///
  /// In en, this message translates to:
  /// **'Translate Screen'**
  String get translate_screen;

  /// No description provided for @source_and_target_cannot_be_the_same.
  ///
  /// In en, this message translates to:
  /// **'Source and target languages cannot be the same'**
  String get source_and_target_cannot_be_the_same;

  /// No description provided for @download_model.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get download_model;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @downloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading...'**
  String get downloading;

  /// No description provided for @overlay_permission_required.
  ///
  /// In en, this message translates to:
  /// **'Overlay Permission Required'**
  String get overlay_permission_required;

  /// No description provided for @overlay_permission_required_content.
  ///
  /// In en, this message translates to:
  /// **'This app needs permission to draw over other apps.'**
  String get overlay_permission_required_content;

  /// No description provided for @grant_permission.
  ///
  /// In en, this message translates to:
  /// **'Grant Permission'**
  String get grant_permission;

  /// No description provided for @language_afrikaans.
  ///
  /// In en, this message translates to:
  /// **'Afrikaans'**
  String get language_afrikaans;

  /// No description provided for @language_albanian.
  ///
  /// In en, this message translates to:
  /// **'Albanian'**
  String get language_albanian;

  /// No description provided for @language_arabic.
  ///
  /// In en, this message translates to:
  /// **'Arabic'**
  String get language_arabic;

  /// No description provided for @language_belarusian.
  ///
  /// In en, this message translates to:
  /// **'Belarusian'**
  String get language_belarusian;

  /// No description provided for @language_bengali.
  ///
  /// In en, this message translates to:
  /// **'Bengali'**
  String get language_bengali;

  /// No description provided for @language_bulgarian.
  ///
  /// In en, this message translates to:
  /// **'Bulgarian'**
  String get language_bulgarian;

  /// No description provided for @language_catalan.
  ///
  /// In en, this message translates to:
  /// **'Catalan'**
  String get language_catalan;

  /// No description provided for @language_chinese.
  ///
  /// In en, this message translates to:
  /// **'Chinese'**
  String get language_chinese;

  /// No description provided for @language_croatian.
  ///
  /// In en, this message translates to:
  /// **'Croatian'**
  String get language_croatian;

  /// No description provided for @language_czech.
  ///
  /// In en, this message translates to:
  /// **'Czech'**
  String get language_czech;

  /// No description provided for @language_danish.
  ///
  /// In en, this message translates to:
  /// **'Danish'**
  String get language_danish;

  /// No description provided for @language_dutch.
  ///
  /// In en, this message translates to:
  /// **'Dutch'**
  String get language_dutch;

  /// No description provided for @language_english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get language_english;

  /// No description provided for @language_esperanto.
  ///
  /// In en, this message translates to:
  /// **'Esperanto'**
  String get language_esperanto;

  /// No description provided for @language_estonian.
  ///
  /// In en, this message translates to:
  /// **'Estonian'**
  String get language_estonian;

  /// No description provided for @language_finnish.
  ///
  /// In en, this message translates to:
  /// **'Finnish'**
  String get language_finnish;

  /// No description provided for @language_french.
  ///
  /// In en, this message translates to:
  /// **'French'**
  String get language_french;

  /// No description provided for @language_galician.
  ///
  /// In en, this message translates to:
  /// **'Galician'**
  String get language_galician;

  /// No description provided for @language_georgian.
  ///
  /// In en, this message translates to:
  /// **'Georgian'**
  String get language_georgian;

  /// No description provided for @language_german.
  ///
  /// In en, this message translates to:
  /// **'German'**
  String get language_german;

  /// No description provided for @language_greek.
  ///
  /// In en, this message translates to:
  /// **'Greek'**
  String get language_greek;

  /// No description provided for @language_gujarati.
  ///
  /// In en, this message translates to:
  /// **'Gujarati'**
  String get language_gujarati;

  /// No description provided for @language_haitian.
  ///
  /// In en, this message translates to:
  /// **'Haitian'**
  String get language_haitian;

  /// No description provided for @language_hebrew.
  ///
  /// In en, this message translates to:
  /// **'Hebrew'**
  String get language_hebrew;

  /// No description provided for @language_hindi.
  ///
  /// In en, this message translates to:
  /// **'Hindi'**
  String get language_hindi;

  /// No description provided for @language_hungarian.
  ///
  /// In en, this message translates to:
  /// **'Hungarian'**
  String get language_hungarian;

  /// No description provided for @language_icelandic.
  ///
  /// In en, this message translates to:
  /// **'Icelandic'**
  String get language_icelandic;

  /// No description provided for @language_indonesian.
  ///
  /// In en, this message translates to:
  /// **'Indonesian'**
  String get language_indonesian;

  /// No description provided for @language_irish.
  ///
  /// In en, this message translates to:
  /// **'Irish'**
  String get language_irish;

  /// No description provided for @language_italian.
  ///
  /// In en, this message translates to:
  /// **'Italian'**
  String get language_italian;

  /// No description provided for @language_japanese.
  ///
  /// In en, this message translates to:
  /// **'Japanese'**
  String get language_japanese;

  /// No description provided for @language_kannada.
  ///
  /// In en, this message translates to:
  /// **'Kannada'**
  String get language_kannada;

  /// No description provided for @language_korean.
  ///
  /// In en, this message translates to:
  /// **'Korean'**
  String get language_korean;

  /// No description provided for @language_latvian.
  ///
  /// In en, this message translates to:
  /// **'Latvian'**
  String get language_latvian;

  /// No description provided for @language_lithuanian.
  ///
  /// In en, this message translates to:
  /// **'Lithuanian'**
  String get language_lithuanian;

  /// No description provided for @language_macedonian.
  ///
  /// In en, this message translates to:
  /// **'Macedonian'**
  String get language_macedonian;

  /// No description provided for @language_malay.
  ///
  /// In en, this message translates to:
  /// **'Malay'**
  String get language_malay;

  /// No description provided for @language_maltese.
  ///
  /// In en, this message translates to:
  /// **'Maltese'**
  String get language_maltese;

  /// No description provided for @language_marathi.
  ///
  /// In en, this message translates to:
  /// **'Marathi'**
  String get language_marathi;

  /// No description provided for @language_norwegian.
  ///
  /// In en, this message translates to:
  /// **'Norwegian'**
  String get language_norwegian;

  /// No description provided for @language_persian.
  ///
  /// In en, this message translates to:
  /// **'Persian'**
  String get language_persian;

  /// No description provided for @language_polish.
  ///
  /// In en, this message translates to:
  /// **'Polish'**
  String get language_polish;

  /// No description provided for @language_portuguese.
  ///
  /// In en, this message translates to:
  /// **'Portuguese'**
  String get language_portuguese;

  /// No description provided for @language_romanian.
  ///
  /// In en, this message translates to:
  /// **'Romanian'**
  String get language_romanian;

  /// No description provided for @language_russian.
  ///
  /// In en, this message translates to:
  /// **'Russian'**
  String get language_russian;

  /// No description provided for @language_slovak.
  ///
  /// In en, this message translates to:
  /// **'Slovak'**
  String get language_slovak;

  /// No description provided for @language_slovenian.
  ///
  /// In en, this message translates to:
  /// **'Slovenian'**
  String get language_slovenian;

  /// No description provided for @language_spanish.
  ///
  /// In en, this message translates to:
  /// **'Spanish'**
  String get language_spanish;

  /// No description provided for @language_swahili.
  ///
  /// In en, this message translates to:
  /// **'Swahili'**
  String get language_swahili;

  /// No description provided for @language_swedish.
  ///
  /// In en, this message translates to:
  /// **'Swedish'**
  String get language_swedish;

  /// No description provided for @language_tagalog.
  ///
  /// In en, this message translates to:
  /// **'Tagalog'**
  String get language_tagalog;

  /// No description provided for @language_tamil.
  ///
  /// In en, this message translates to:
  /// **'Tamil'**
  String get language_tamil;

  /// No description provided for @language_telugu.
  ///
  /// In en, this message translates to:
  /// **'Telugu'**
  String get language_telugu;

  /// No description provided for @language_thai.
  ///
  /// In en, this message translates to:
  /// **'Thai'**
  String get language_thai;

  /// No description provided for @language_turkish.
  ///
  /// In en, this message translates to:
  /// **'Turkish'**
  String get language_turkish;

  /// No description provided for @language_ukrainian.
  ///
  /// In en, this message translates to:
  /// **'Ukrainian'**
  String get language_ukrainian;

  /// No description provided for @language_urdu.
  ///
  /// In en, this message translates to:
  /// **'Urdu'**
  String get language_urdu;

  /// No description provided for @language_vietnamese.
  ///
  /// In en, this message translates to:
  /// **'Vietnamese'**
  String get language_vietnamese;

  /// No description provided for @language_welsh.
  ///
  /// In en, this message translates to:
  /// **'Welsh'**
  String get language_welsh;

  /// No description provided for @enjoying_app.
  ///
  /// In en, this message translates to:
  /// **'Enjoying Screen Translate?'**
  String get enjoying_app;

  /// No description provided for @review_prompt_message.
  ///
  /// In en, this message translates to:
  /// **'We\'d love to hear your feedback! Would you like to rate the app on Google Play?'**
  String get review_prompt_message;

  /// No description provided for @rate_now.
  ///
  /// In en, this message translates to:
  /// **'Rate Now'**
  String get rate_now;

  /// No description provided for @not_now.
  ///
  /// In en, this message translates to:
  /// **'Not Now'**
  String get not_now;

  /// No description provided for @cannot_open_store.
  ///
  /// In en, this message translates to:
  /// **'Could not open Google Play Store'**
  String get cannot_open_store;

  /// No description provided for @go_to_settings.
  ///
  /// In en, this message translates to:
  /// **'Go to Settings'**
  String get go_to_settings;

  /// No description provided for @translation_mode_on_device.
  ///
  /// In en, this message translates to:
  /// **'On-Device Translation'**
  String get translation_mode_on_device;

  /// No description provided for @translation_mode_on_device_description.
  ///
  /// In en, this message translates to:
  /// **'Uses built-in translation models on your device. Fast and works offline, but may have limited language support and accuracy.'**
  String get translation_mode_on_device_description;

  /// No description provided for @translation_mode_ai.
  ///
  /// In en, this message translates to:
  /// **'AI-Powered Translation'**
  String get translation_mode_ai;

  /// No description provided for @translation_mode_ai_description.
  ///
  /// In en, this message translates to:
  /// **'Uses advanced AI models for more accurate and contextual translations. Requires an internet connection and API key.'**
  String get translation_mode_ai_description;

  /// No description provided for @translation_mode_title.
  ///
  /// In en, this message translates to:
  /// **'Translation Mode'**
  String get translation_mode_title;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @translation_settings_title.
  ///
  /// In en, this message translates to:
  /// **'Translation Settings'**
  String get translation_settings_title;

  /// No description provided for @translation_quality_section.
  ///
  /// In en, this message translates to:
  /// **'TRANSLATION QUALITY'**
  String get translation_quality_section;

  /// No description provided for @mode_quick_title.
  ///
  /// In en, this message translates to:
  /// **'Quick'**
  String get mode_quick_title;

  /// No description provided for @mode_quick_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Instant · Always available · No setup needed'**
  String get mode_quick_subtitle;

  /// No description provided for @mode_ai_enhanced_title.
  ///
  /// In en, this message translates to:
  /// **'AI Enhanced'**
  String get mode_ai_enhanced_title;

  /// No description provided for @onnx_disabled_notice.
  ///
  /// In en, this message translates to:
  /// **'AI Enhanced stopped unexpectedly on this device, so Quick translation is used instead. You can turn it back on in Settings.'**
  String get onnx_disabled_notice;

  /// No description provided for @mode_ai_enhanced_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Better quality · Works offline · Download a language pack'**
  String get mode_ai_enhanced_subtitle;

  /// No description provided for @mode_cloud_title.
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get mode_cloud_title;

  /// No description provided for @mode_cloud_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Best quality · Requires internet · No setup needed'**
  String get mode_cloud_subtitle;

  /// No description provided for @mode_cloud_ready.
  ///
  /// In en, this message translates to:
  /// **'Ready to use — no API key needed'**
  String get mode_cloud_ready;

  /// No description provided for @mode_cloud_data_notice.
  ///
  /// In en, this message translates to:
  /// **'Cloud sends recognized text to our server (translate.wtao.top), which passes it to Groq, an AI provider, for translation. Our server does not store the text. Groq does not store it or use it for training (Zero Data Retention), and receives no account or device identifiers. Quick and AI Enhanced run entirely on your device, and if Cloud is unavailable the app falls back to Quick.'**
  String get mode_cloud_data_notice;

  /// No description provided for @translation_mode_cloud_description.
  ///
  /// In en, this message translates to:
  /// **'Best quality for manga and games, no setup needed. Requires internet. Recognized text goes to our server, then to Groq, an AI provider, for translation. It is not stored or used for training.'**
  String get translation_mode_cloud_description;

  /// No description provided for @language_packs_header.
  ///
  /// In en, this message translates to:
  /// **'Language Packs  ·  ~{size} each'**
  String language_packs_header(String size);

  /// No description provided for @pack_downloading_progress.
  ///
  /// In en, this message translates to:
  /// **'Downloading… {percent}%'**
  String pack_downloading_progress(String percent);

  /// No description provided for @pack_ready_to_use.
  ///
  /// In en, this message translates to:
  /// **'Ready to use'**
  String get pack_ready_to_use;

  /// No description provided for @pack_failed_tap_retry.
  ///
  /// In en, this message translates to:
  /// **'Failed — tap Retry'**
  String get pack_failed_tap_retry;

  /// No description provided for @pack_ready_badge.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get pack_ready_badge;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @pack_is_ready_snackbar.
  ///
  /// In en, this message translates to:
  /// **'{name} is ready!'**
  String pack_is_ready_snackbar(String name);

  /// No description provided for @download_failed_connection.
  ///
  /// In en, this message translates to:
  /// **'Download failed. Please check your connection.'**
  String get download_failed_connection;

  /// No description provided for @remove_language_pack_title.
  ///
  /// In en, this message translates to:
  /// **'Remove language pack?'**
  String get remove_language_pack_title;

  /// No description provided for @remove_ai_pack_confirm.
  ///
  /// In en, this message translates to:
  /// **'Remove the offline AI pack for {name}?'**
  String remove_ai_pack_confirm(String name);

  /// No description provided for @remove_quick_pack_confirm.
  ///
  /// In en, this message translates to:
  /// **'Remove the offline Quick-translation pack for {name}?'**
  String remove_quick_pack_confirm(String name);

  /// No description provided for @failed_to_remove_pack.
  ///
  /// In en, this message translates to:
  /// **'Failed to remove language pack.'**
  String get failed_to_remove_pack;

  /// No description provided for @advanced_section_label.
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get advanced_section_label;

  /// No description provided for @text_merge_sensitivity_title.
  ///
  /// In en, this message translates to:
  /// **'Text merge sensitivity'**
  String get text_merge_sensitivity_title;

  /// No description provided for @text_merge_sensitivity_description.
  ///
  /// In en, this message translates to:
  /// **'Controls how nearby text blocks are grouped. Reduce if translation accuracy drops.'**
  String get text_merge_sensitivity_description;

  /// No description provided for @merge_precise.
  ///
  /// In en, this message translates to:
  /// **'Precise'**
  String get merge_precise;

  /// No description provided for @merge_aggressive.
  ///
  /// In en, this message translates to:
  /// **'Aggressive'**
  String get merge_aggressive;

  /// No description provided for @select_language_pair_hint.
  ///
  /// In en, this message translates to:
  /// **'Select a language pair'**
  String get select_language_pair_hint;

  /// No description provided for @download_ai_model_title.
  ///
  /// In en, this message translates to:
  /// **'Download local AI model?'**
  String get download_ai_model_title;

  /// No description provided for @download_ai_model_description.
  ///
  /// In en, this message translates to:
  /// **'This pack is typically 100–500MB. It downloads in the background; this pair will be ready to use once it finishes.'**
  String get download_ai_model_description;

  /// No description provided for @error_prefix.
  ///
  /// In en, this message translates to:
  /// **'Error: {error}'**
  String error_prefix(String error);

  /// No description provided for @translate_image_button.
  ///
  /// In en, this message translates to:
  /// **'Translate Image'**
  String get translate_image_button;

  /// No description provided for @choose_translation_text.
  ///
  /// In en, this message translates to:
  /// **'Choose how you want to translate text'**
  String get choose_translation_text;

  /// No description provided for @download_language_pack_title.
  ///
  /// In en, this message translates to:
  /// **'Download a Language Pack'**
  String get download_language_pack_title;

  /// No description provided for @download_language_pack_content.
  ///
  /// In en, this message translates to:
  /// **'To use AI Enhanced mode, download a language pack first.\n\nGo to Settings to download one.'**
  String get download_language_pack_content;

  /// No description provided for @mode_ai_short_label.
  ///
  /// In en, this message translates to:
  /// **'AI'**
  String get mode_ai_short_label;

  /// No description provided for @mode_cloud_short_label.
  ///
  /// In en, this message translates to:
  /// **'Cloud'**
  String get mode_cloud_short_label;

  /// No description provided for @image_translation_title.
  ///
  /// In en, this message translates to:
  /// **'Image Translation'**
  String get image_translation_title;

  /// No description provided for @send_feedback.
  ///
  /// In en, this message translates to:
  /// **'Send Feedback'**
  String get send_feedback;

  /// No description provided for @send_feedback_subtitle.
  ///
  /// In en, this message translates to:
  /// **'Report a bug or suggest a feature'**
  String get send_feedback_subtitle;

  /// No description provided for @ai_pair_unsupported_title.
  ///
  /// In en, this message translates to:
  /// **'Language Not Supported Yet'**
  String get ai_pair_unsupported_title;

  /// No description provided for @ai_pair_unsupported_content.
  ///
  /// In en, this message translates to:
  /// **'AI mode doesn\'t have a model for this language pair yet. Let us know you\'d like it — it helps us decide what to build next.'**
  String get ai_pair_unsupported_content;

  /// No description provided for @request_language_pair.
  ///
  /// In en, this message translates to:
  /// **'Request This Language'**
  String get request_language_pair;

  /// No description provided for @language_request_sent.
  ///
  /// In en, this message translates to:
  /// **'Thanks! We\'ve noted your request.'**
  String get language_request_sent;

  /// Shown instead of a percentage while a model download is paused waiting for the network
  ///
  /// In en, this message translates to:
  /// **'Waiting for network…'**
  String get pack_waiting_for_network;

  /// Toast when translating needs a language model that isn't downloaded yet
  ///
  /// In en, this message translates to:
  /// **'Downloading language model (~30 MB). Please wait…'**
  String get downloading_language_model_toast;

  /// No description provided for @download_failed_title.
  ///
  /// In en, this message translates to:
  /// **'Language pack download failed'**
  String get download_failed_title;

  /// No description provided for @download_failed_body.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t download \"{pack}\" after several tries. Check your connection, retry, or switch to Cloud (no offline pack needed).'**
  String download_failed_body(String pack);

  /// No description provided for @switch_to_cloud.
  ///
  /// In en, this message translates to:
  /// **'Switch to Cloud'**
  String get switch_to_cloud;

  /// No description provided for @send_feedback_by_email.
  ///
  /// In en, this message translates to:
  /// **'Send feedback by email'**
  String get send_feedback_by_email;

  /// No description provided for @first_failure_title.
  ///
  /// In en, this message translates to:
  /// **'Nothing was translated. What happened?'**
  String get first_failure_title;

  /// No description provided for @first_failure_no_text.
  ///
  /// In en, this message translates to:
  /// **'No text was found on screen'**
  String get first_failure_no_text;

  /// No description provided for @first_failure_wrong.
  ///
  /// In en, this message translates to:
  /// **'The translation was wrong'**
  String get first_failure_wrong;

  /// No description provided for @first_failure_slow.
  ///
  /// In en, this message translates to:
  /// **'It was too slow'**
  String get first_failure_slow;

  /// No description provided for @overlay_permission_not_granted.
  ///
  /// In en, this message translates to:
  /// **'Translations can\'t appear yet: turn on \"Display over other apps\" for Screen Translate, then come back.'**
  String get overlay_permission_not_granted;

  /// No description provided for @screen_capture_not_granted.
  ///
  /// In en, this message translates to:
  /// **'Screen capture wasn\'t allowed, so nothing can be translated. Tap Start again and allow screen capture.'**
  String get screen_capture_not_granted;

  /// No description provided for @paywall_title.
  ///
  /// In en, this message translates to:
  /// **'You\'ve used today\'s free translations'**
  String get paywall_title;

  /// Lite paywall body; limit = free translations per day
  ///
  /// In en, this message translates to:
  /// **'Screen Translator Lite includes {limit} free translations a day. Unlock Pro once for unlimited translations.'**
  String paywall_body(int limit);

  /// No description provided for @paywall_benefit_unlimited.
  ///
  /// In en, this message translates to:
  /// **'Unlimited translations, every day'**
  String get paywall_benefit_unlimited;

  /// No description provided for @paywall_benefit_once.
  ///
  /// In en, this message translates to:
  /// **'One-time purchase, no subscription'**
  String get paywall_benefit_once;

  /// Lite paywall buy button; price is Google Play's localized price
  ///
  /// In en, this message translates to:
  /// **'Unlock Pro · {price}'**
  String paywall_unlock_button(String price);

  /// No description provided for @paywall_unlock_button_no_price.
  ///
  /// In en, this message translates to:
  /// **'Unlock Pro'**
  String get paywall_unlock_button_no_price;

  /// No description provided for @paywall_restore.
  ///
  /// In en, this message translates to:
  /// **'Restore purchase'**
  String get paywall_restore;

  /// No description provided for @paywall_not_now.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get paywall_not_now;

  /// No description provided for @paywall_store_unavailable.
  ///
  /// In en, this message translates to:
  /// **'Google Play isn\'t available right now. Please try again later.'**
  String get paywall_store_unavailable;

  /// No description provided for @paywall_pro_unlocked.
  ///
  /// In en, this message translates to:
  /// **'Pro unlocked: unlimited translations!'**
  String get paywall_pro_unlocked;

  /// No description provided for @paywall_reset_hint.
  ///
  /// In en, this message translates to:
  /// **'Free translations reset at midnight.'**
  String get paywall_reset_hint;

  /// No description provided for @paywall_plan_yearly.
  ///
  /// In en, this message translates to:
  /// **'Yearly'**
  String get paywall_plan_yearly;

  /// No description provided for @paywall_plan_monthly.
  ///
  /// In en, this message translates to:
  /// **'Monthly'**
  String get paywall_plan_monthly;

  /// No description provided for @paywall_plan_lifetime.
  ///
  /// In en, this message translates to:
  /// **'Lifetime'**
  String get paywall_plan_lifetime;

  /// Lite paywall plan price; price is Google Play's localized yearly price
  ///
  /// In en, this message translates to:
  /// **'{price} / year'**
  String paywall_price_per_year(String price);

  /// Lite paywall plan price; price is Google Play's localized monthly price
  ///
  /// In en, this message translates to:
  /// **'{price} / month'**
  String paywall_price_per_month(String price);

  /// Lite paywall plan price for the one-time unlock; price is Google Play's localized price
  ///
  /// In en, this message translates to:
  /// **'{price} once'**
  String paywall_price_once(String price);

  /// No description provided for @paywall_continue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get paywall_continue;

  /// No description provided for @paywall_subscription_terms.
  ///
  /// In en, this message translates to:
  /// **'Subscriptions renew automatically until cancelled. Cancel anytime in Google Play.'**
  String get paywall_subscription_terms;

  /// Lite paywall body when several plans are offered; limit = free translations per day
  ///
  /// In en, this message translates to:
  /// **'Screen Translator Lite includes {limit} free translations a day. Go Pro for unlimited translations.'**
  String paywall_body_plans(int limit);

  /// No description provided for @paywall_benefit_cancel_anytime.
  ///
  /// In en, this message translates to:
  /// **'Cancel anytime'**
  String get paywall_benefit_cancel_anytime;

  /// Lite home screen: free translations left today
  ///
  /// In en, this message translates to:
  /// **'Free translations left today: {count}'**
  String lite_remaining_today(int count);

  /// Title of the dialog shown just before Android's screen-capture consent prompt
  ///
  /// In en, this message translates to:
  /// **'Allow screen capture'**
  String get screen_capture_permission_required;

  /// Why the app needs screen capture, answering the system prompt's warning
  ///
  /// In en, this message translates to:
  /// **'To translate what you see, the app has to read your screen. Android will ask next and warns about everything on screen — this app only reads text, on your device. Nothing is uploaded, recorded or saved, and you can stop any time.'**
  String get screen_capture_permission_required_content;

  /// No description provided for @download_model_not_recognized.
  ///
  /// In en, this message translates to:
  /// **'The downloaded \"{pack}\" pack could not be recognized by the translation engine. Retry the download or send feedback.'**
  String download_model_not_recognized(Object pack);

  /// No description provided for @onboarding_welcome_title.
  ///
  /// In en, this message translates to:
  /// **'Read any app in your language'**
  String get onboarding_welcome_title;

  /// No description provided for @onboarding_welcome_body.
  ///
  /// In en, this message translates to:
  /// **'Translations appear right on top of games, manga and chats. Try it on this sample.'**
  String get onboarding_welcome_body;

  /// No description provided for @onboarding_try_sample.
  ///
  /// In en, this message translates to:
  /// **'Translate this sample'**
  String get onboarding_try_sample;

  /// No description provided for @onboarding_show_original.
  ///
  /// In en, this message translates to:
  /// **'Show original'**
  String get onboarding_show_original;

  /// No description provided for @onboarding_sample_line1.
  ///
  /// In en, this message translates to:
  /// **'Wait! Don\'t open that door!'**
  String get onboarding_sample_line1;

  /// No description provided for @onboarding_sample_line2.
  ///
  /// In en, this message translates to:
  /// **'Too late... it\'s already open.'**
  String get onboarding_sample_line2;

  /// No description provided for @onboarding_sample_note.
  ///
  /// In en, this message translates to:
  /// **'A sample with a prepared translation. Works offline, no permission needed.'**
  String get onboarding_sample_note;

  /// No description provided for @onboarding_continue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get onboarding_continue;

  /// No description provided for @onboarding_skip.
  ///
  /// In en, this message translates to:
  /// **'Skip for now'**
  String get onboarding_skip;

  /// No description provided for @onboarding_overlay_title.
  ///
  /// In en, this message translates to:
  /// **'Show translations over other apps'**
  String get onboarding_overlay_title;

  /// No description provided for @onboarding_overlay_body.
  ///
  /// In en, this message translates to:
  /// **'Translations are drawn on top of the app you are reading, and Android needs your OK for that. Find {app} in the list, turn it on, then come back here.'**
  String onboarding_overlay_body(String app);

  /// No description provided for @onboarding_granted.
  ///
  /// In en, this message translates to:
  /// **'Allowed'**
  String get onboarding_granted;

  /// No description provided for @onboarding_not_granted.
  ///
  /// In en, this message translates to:
  /// **'Not allowed yet'**
  String get onboarding_not_granted;

  /// No description provided for @onboarding_capture_body.
  ///
  /// In en, this message translates to:
  /// **'To translate, the app reads the text on your screen. Android asks for this each time you start, so there is nothing to turn on now. When it asks, choose the app you want to read or the entire screen. You can stop any time.'**
  String get onboarding_capture_body;

  /// No description provided for @onboarding_mode_title.
  ///
  /// In en, this message translates to:
  /// **'Choose how to translate'**
  String get onboarding_mode_title;

  /// No description provided for @onboarding_recommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get onboarding_recommended;

  /// No description provided for @onboarding_use_cloud.
  ///
  /// In en, this message translates to:
  /// **'Agree and use Cloud'**
  String get onboarding_use_cloud;

  /// No description provided for @onboarding_use_quick.
  ///
  /// In en, this message translates to:
  /// **'Use Quick'**
  String get onboarding_use_quick;

  /// No description provided for @onboarding_reopen.
  ///
  /// In en, this message translates to:
  /// **'Show the setup guide'**
  String get onboarding_reopen;

  /// No description provided for @screen_capture_permission_required_content_cloud.
  ///
  /// In en, this message translates to:
  /// **'To translate what you see, the app has to read your screen. Android will ask next and warns about everything on screen — this app only reads text. In Cloud mode the recognized text is sent to our server, which passes it to Groq, an AI provider, for translation. It is not stored or used for training. You can stop any time.'**
  String get screen_capture_permission_required_content_cloud;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
        'ar',
        'bg',
        'bn',
        'cs',
        'da',
        'de',
        'el',
        'en',
        'es',
        'et',
        'fa',
        'fi',
        'fr',
        'he',
        'hi',
        'hr',
        'hu',
        'id',
        'it',
        'ja',
        'ko',
        'lt',
        'nl',
        'no',
        'pl',
        'pt',
        'ro',
        'ru',
        'sk',
        'sl',
        'sv',
        'th',
        'tr',
        'vi',
        'zh'
      ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'bg':
      return AppLocalizationsBg();
    case 'bn':
      return AppLocalizationsBn();
    case 'cs':
      return AppLocalizationsCs();
    case 'da':
      return AppLocalizationsDa();
    case 'de':
      return AppLocalizationsDe();
    case 'el':
      return AppLocalizationsEl();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'et':
      return AppLocalizationsEt();
    case 'fa':
      return AppLocalizationsFa();
    case 'fi':
      return AppLocalizationsFi();
    case 'fr':
      return AppLocalizationsFr();
    case 'he':
      return AppLocalizationsHe();
    case 'hi':
      return AppLocalizationsHi();
    case 'hr':
      return AppLocalizationsHr();
    case 'hu':
      return AppLocalizationsHu();
    case 'id':
      return AppLocalizationsId();
    case 'it':
      return AppLocalizationsIt();
    case 'ja':
      return AppLocalizationsJa();
    case 'ko':
      return AppLocalizationsKo();
    case 'lt':
      return AppLocalizationsLt();
    case 'nl':
      return AppLocalizationsNl();
    case 'no':
      return AppLocalizationsNo();
    case 'pl':
      return AppLocalizationsPl();
    case 'pt':
      return AppLocalizationsPt();
    case 'ro':
      return AppLocalizationsRo();
    case 'ru':
      return AppLocalizationsRu();
    case 'sk':
      return AppLocalizationsSk();
    case 'sl':
      return AppLocalizationsSl();
    case 'sv':
      return AppLocalizationsSv();
    case 'th':
      return AppLocalizationsTh();
    case 'tr':
      return AppLocalizationsTr();
    case 'vi':
      return AppLocalizationsVi();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
