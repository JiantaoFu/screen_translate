// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get app_title => 'Screen Translate';

  @override
  String get app_title_lite => 'Screen Translator Lite';

  @override
  String get source_language => 'From';

  @override
  String get target_language => 'To';

  @override
  String get stop_translation => 'Stop Translation';

  @override
  String get translate_screen => 'Translate Screen';

  @override
  String get source_and_target_cannot_be_the_same =>
      'Source and target languages cannot be the same';

  @override
  String get download_model => 'Download';

  @override
  String get cancel => 'Cancel';

  @override
  String get remove => 'Remove';

  @override
  String get downloading => 'Downloading...';

  @override
  String get overlay_permission_required => 'Overlay Permission Required';

  @override
  String get overlay_permission_required_content =>
      'This app needs permission to draw over other apps.';

  @override
  String get grant_permission => 'Grant Permission';

  @override
  String get language_afrikaans => 'Afrikaans';

  @override
  String get language_albanian => 'Albanian';

  @override
  String get language_arabic => 'Arabic';

  @override
  String get language_belarusian => 'Belarusian';

  @override
  String get language_bengali => 'Bengali';

  @override
  String get language_bulgarian => 'Bulgarian';

  @override
  String get language_catalan => 'Catalan';

  @override
  String get language_chinese => 'Chinese';

  @override
  String get language_croatian => 'Croatian';

  @override
  String get language_czech => 'Czech';

  @override
  String get language_danish => 'Danish';

  @override
  String get language_dutch => 'Dutch';

  @override
  String get language_english => 'English';

  @override
  String get language_esperanto => 'Esperanto';

  @override
  String get language_estonian => 'Estonian';

  @override
  String get language_finnish => 'Finnish';

  @override
  String get language_french => 'French';

  @override
  String get language_galician => 'Galician';

  @override
  String get language_georgian => 'Georgian';

  @override
  String get language_german => 'German';

  @override
  String get language_greek => 'Greek';

  @override
  String get language_gujarati => 'Gujarati';

  @override
  String get language_haitian => 'Haitian';

  @override
  String get language_hebrew => 'Hebrew';

  @override
  String get language_hindi => 'Hindi';

  @override
  String get language_hungarian => 'Hungarian';

  @override
  String get language_icelandic => 'Icelandic';

  @override
  String get language_indonesian => 'Indonesian';

  @override
  String get language_irish => 'Irish';

  @override
  String get language_italian => 'Italian';

  @override
  String get language_japanese => 'Japanese';

  @override
  String get language_kannada => 'Kannada';

  @override
  String get language_korean => 'Korean';

  @override
  String get language_latvian => 'Latvian';

  @override
  String get language_lithuanian => 'Lithuanian';

  @override
  String get language_macedonian => 'Macedonian';

  @override
  String get language_malay => 'Malay';

  @override
  String get language_maltese => 'Maltese';

  @override
  String get language_marathi => 'Marathi';

  @override
  String get language_norwegian => 'Norwegian';

  @override
  String get language_persian => 'Persian';

  @override
  String get language_polish => 'Polish';

  @override
  String get language_portuguese => 'Portuguese';

  @override
  String get language_romanian => 'Romanian';

  @override
  String get language_russian => 'Russian';

  @override
  String get language_slovak => 'Slovak';

  @override
  String get language_slovenian => 'Slovenian';

  @override
  String get language_spanish => 'Spanish';

  @override
  String get language_swahili => 'Swahili';

  @override
  String get language_swedish => 'Swedish';

  @override
  String get language_tagalog => 'Tagalog';

  @override
  String get language_tamil => 'Tamil';

  @override
  String get language_telugu => 'Telugu';

  @override
  String get language_thai => 'Thai';

  @override
  String get language_turkish => 'Turkish';

  @override
  String get language_ukrainian => 'Ukrainian';

  @override
  String get language_urdu => 'Urdu';

  @override
  String get language_vietnamese => 'Vietnamese';

  @override
  String get language_welsh => 'Welsh';

  @override
  String get enjoying_app => 'Enjoying Screen Translate?';

  @override
  String get review_prompt_message =>
      'We\'d love to hear your feedback! Would you like to rate the app on Google Play?';

  @override
  String get rate_now => 'Rate Now';

  @override
  String get not_now => 'Not Now';

  @override
  String get cannot_open_store => 'Could not open Google Play Store';

  @override
  String get go_to_settings => 'Go to Settings';

  @override
  String get translation_mode_on_device => 'On-Device Translation';

  @override
  String get translation_mode_on_device_description =>
      'Uses built-in translation models on your device. Fast and works offline, but may have limited language support and accuracy.';

  @override
  String get translation_mode_ai => 'AI-Powered Translation';

  @override
  String get translation_mode_ai_description =>
      'Uses advanced AI models for more accurate and contextual translations. Requires an internet connection and API key.';

  @override
  String get translation_mode_title => 'Translation Mode';

  @override
  String get close => 'Close';

  @override
  String get translation_settings_title => 'Translation Settings';

  @override
  String get translation_quality_section => 'TRANSLATION QUALITY';

  @override
  String get mode_quick_title => 'Quick';

  @override
  String get mode_quick_subtitle =>
      'Instant · Always available · No setup needed';

  @override
  String get mode_ai_enhanced_title => 'AI Enhanced';

  @override
  String get onnx_disabled_notice =>
      'AI Enhanced stopped unexpectedly on this device, so Quick translation is used instead. You can turn it back on in Settings.';

  @override
  String get mode_ai_enhanced_subtitle =>
      'Better quality · Works offline · Download a language pack';

  @override
  String get mode_cloud_title => 'Cloud';

  @override
  String get mode_cloud_subtitle =>
      'Best quality · Requires internet · No setup needed';

  @override
  String get mode_cloud_ready => 'Ready to use — no API key needed';

  @override
  String get mode_cloud_data_notice =>
      'Cloud sends recognized text to our server (translate.wtao.top), which passes it to Groq, an AI provider, for translation. Our server does not store the text. Groq does not store it or use it for training (Zero Data Retention), and receives no account or device identifiers. Quick and AI Enhanced run entirely on your device, and if Cloud is unavailable the app falls back to Quick.';

  @override
  String get translation_mode_cloud_description =>
      'Best quality for manga and games, no setup needed. Requires internet. Recognized text goes to our server, then to Groq, an AI provider, for translation. It is not stored or used for training.';

  @override
  String language_packs_header(String size) {
    return 'Language Packs  ·  ~$size each';
  }

  @override
  String pack_downloading_progress(String percent) {
    return 'Downloading… $percent%';
  }

  @override
  String get pack_ready_to_use => 'Ready to use';

  @override
  String get pack_failed_tap_retry => 'Failed — tap Retry';

  @override
  String get pack_ready_badge => 'Ready';

  @override
  String get retry => 'Retry';

  @override
  String pack_is_ready_snackbar(String name) {
    return '$name is ready!';
  }

  @override
  String get download_failed_connection =>
      'Download failed. Please check your connection.';

  @override
  String get remove_language_pack_title => 'Remove language pack?';

  @override
  String remove_ai_pack_confirm(String name) {
    return 'Remove the offline AI pack for $name?';
  }

  @override
  String remove_quick_pack_confirm(String name) {
    return 'Remove the offline Quick-translation pack for $name?';
  }

  @override
  String get failed_to_remove_pack => 'Failed to remove language pack.';

  @override
  String get advanced_section_label => 'Advanced';

  @override
  String get text_merge_sensitivity_title => 'Text merge sensitivity';

  @override
  String get text_merge_sensitivity_description =>
      'Controls how nearby text blocks are grouped. Reduce if translation accuracy drops.';

  @override
  String get merge_precise => 'Precise';

  @override
  String get merge_aggressive => 'Aggressive';

  @override
  String get select_language_pair_hint => 'Select a language pair';

  @override
  String get download_ai_model_title => 'Download local AI model?';

  @override
  String get download_ai_model_description =>
      'This pack is typically 100–500MB. It downloads in the background; this pair will be ready to use once it finishes.';

  @override
  String error_prefix(String error) {
    return 'Error: $error';
  }

  @override
  String get translate_image_button => 'Translate Image';

  @override
  String get choose_translation_text => 'Choose how you want to translate text';

  @override
  String get download_language_pack_title => 'Download a Language Pack';

  @override
  String get download_language_pack_content =>
      'To use AI Enhanced mode, download a language pack first.\n\nGo to Settings to download one.';

  @override
  String get mode_ai_short_label => 'AI';

  @override
  String get mode_cloud_short_label => 'Cloud';

  @override
  String get image_translation_title => 'Image Translation';

  @override
  String get send_feedback => 'Send Feedback';

  @override
  String get send_feedback_subtitle => 'Report a bug or suggest a feature';

  @override
  String get ai_pair_unsupported_title => 'Language Not Supported Yet';

  @override
  String get ai_pair_unsupported_content =>
      'AI mode doesn\'t have a model for this language pair yet. Let us know you\'d like it — it helps us decide what to build next.';

  @override
  String get request_language_pair => 'Request This Language';

  @override
  String get language_request_sent => 'Thanks! We\'ve noted your request.';

  @override
  String get pack_waiting_for_network => 'Waiting for network…';

  @override
  String get downloading_language_model_toast =>
      'Downloading language model (~30 MB). Please wait…';

  @override
  String get download_failed_title => 'Language pack download failed';

  @override
  String download_failed_body(String pack) {
    return 'Couldn\'t download \"$pack\" after several tries. Check your connection, retry, or switch to Cloud (no offline pack needed).';
  }

  @override
  String get switch_to_cloud => 'Switch to Cloud';

  @override
  String get send_feedback_by_email => 'Send feedback by email';

  @override
  String get first_failure_title => 'Nothing was translated. What happened?';

  @override
  String get first_failure_no_text => 'No text was found on screen';

  @override
  String get first_failure_wrong => 'The translation was wrong';

  @override
  String get first_failure_slow => 'It was too slow';

  @override
  String get overlay_permission_not_granted =>
      'Translations can\'t appear yet: turn on \"Display over other apps\" for Screen Translate, then come back.';

  @override
  String get screen_capture_not_granted =>
      'Screen capture wasn\'t allowed, so nothing can be translated. Tap Start again and allow screen capture.';

  @override
  String get paywall_title => 'You\'ve used today\'s free translations';

  @override
  String paywall_body(int limit) {
    return 'Screen Translator Lite includes $limit free translations a day. Unlock Pro once for unlimited translations.';
  }

  @override
  String get paywall_benefit_unlimited => 'Unlimited translations, every day';

  @override
  String get paywall_benefit_once => 'One-time purchase, no subscription';

  @override
  String paywall_unlock_button(String price) {
    return 'Unlock Pro · $price';
  }

  @override
  String get paywall_unlock_button_no_price => 'Unlock Pro';

  @override
  String get paywall_restore => 'Restore purchase';

  @override
  String get paywall_not_now => 'Not now';

  @override
  String get paywall_store_unavailable =>
      'Google Play isn\'t available right now. Please try again later.';

  @override
  String get paywall_pro_unlocked => 'Pro unlocked: unlimited translations!';

  @override
  String get paywall_reset_hint => 'Free translations reset at midnight.';

  @override
  String get paywall_plan_yearly => 'Yearly';

  @override
  String get paywall_plan_monthly => 'Monthly';

  @override
  String get paywall_plan_lifetime => 'Lifetime';

  @override
  String paywall_price_per_year(String price) {
    return '$price / year';
  }

  @override
  String paywall_price_per_month(String price) {
    return '$price / month';
  }

  @override
  String paywall_price_once(String price) {
    return '$price once';
  }

  @override
  String get paywall_continue => 'Continue';

  @override
  String get paywall_subscription_terms =>
      'Subscriptions renew automatically until cancelled. Cancel anytime in Google Play.';

  @override
  String paywall_body_plans(int limit) {
    return 'Screen Translator Lite includes $limit free translations a day. Go Pro for unlimited translations.';
  }

  @override
  String get paywall_benefit_cancel_anytime => 'Cancel anytime';

  @override
  String lite_remaining_today(int count) {
    return 'Free translations left today: $count';
  }

  @override
  String get screen_capture_permission_required => 'Allow screen capture';

  @override
  String get screen_capture_permission_required_content =>
      'To translate what you see, the app has to read your screen. Android will ask next and warns about everything on screen — this app only reads text, on your device. Nothing is uploaded, recorded or saved, and you can stop any time.';

  @override
  String download_model_not_recognized(Object pack) {
    return 'The downloaded \"$pack\" pack could not be recognized by the translation engine. Retry the download or send feedback.';
  }

  @override
  String get onboarding_welcome_title => 'Read any app in your language';

  @override
  String get onboarding_welcome_body =>
      'Translations appear right on top of games, manga and chats. Try it on this sample.';

  @override
  String get onboarding_try_sample => 'Translate this sample';

  @override
  String get onboarding_show_original => 'Show original';

  @override
  String get onboarding_sample_line1 => 'Wait! Don\'t open that door!';

  @override
  String get onboarding_sample_line2 => 'Too late... it\'s already open.';

  @override
  String get onboarding_sample_note =>
      'A sample with a prepared translation. Works offline, no permission needed.';

  @override
  String get onboarding_continue => 'Continue';

  @override
  String get onboarding_skip => 'Skip for now';

  @override
  String get onboarding_overlay_title => 'Show translations over other apps';

  @override
  String onboarding_overlay_body(String app) {
    return 'Translations are drawn on top of the app you are reading, and Android needs your OK for that. Find $app in the list, turn it on, then come back here.';
  }

  @override
  String get onboarding_granted => 'Allowed';

  @override
  String get onboarding_not_granted => 'Not allowed yet';

  @override
  String get onboarding_capture_body =>
      'To translate, the app reads the text on your screen. Android asks for this each time you start, so there is nothing to turn on now. When it asks, choose the app you want to read or the entire screen. You can stop any time.';

  @override
  String get onboarding_mode_title => 'Choose how to translate';

  @override
  String get onboarding_recommended => 'Recommended';

  @override
  String get onboarding_use_cloud => 'Agree and use Cloud';

  @override
  String get onboarding_use_quick => 'Use Quick';

  @override
  String get onboarding_reopen => 'Show the setup guide';

  @override
  String get screen_capture_permission_required_content_cloud =>
      'To translate what you see, the app has to read your screen. Android will ask next and warns about everything on screen — this app only reads text. In Cloud mode the recognized text is sent to our server, which passes it to Groq, an AI provider, for translation. It is not stored or used for training. You can stop any time.';
}
