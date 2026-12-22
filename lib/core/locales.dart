import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Material's own words, for the two languages the app has. The official
/// package brings eighty languages and their calendars, which would be a
/// noticeable part of the download.
const localeDelegates = <LocalizationsDelegate<Object?>>[
  _Delegate<MaterialLocalizations>(DefaultMaterialLocalizations(), _Arabic()),
  _Delegate<WidgetsLocalizations>(DefaultWidgetsLocalizations(), _ArabicWidgets()),
  // Asked for by shared parts, but nothing of iOS's look is ever on screen here.
  _Delegate<CupertinoLocalizations>(DefaultCupertinoLocalizations(), DefaultCupertinoLocalizations()),
];

class _Delegate<T> extends LocalizationsDelegate<T> {
  const _Delegate(this.en, this.ar);
  final T en, ar;

  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<T> load(Locale locale) => SynchronousFuture(locale.languageCode == 'ar' ? ar : en);
  @override
  bool shouldReload(_Delegate<T> old) => false;
}

class _ArabicWidgets extends DefaultWidgetsLocalizations {
  const _ArabicWidgets();

  @override
  TextDirection get textDirection => TextDirection.rtl;
  @override
  String get copyButtonLabel => 'نسخ';
  @override
  String get cutButtonLabel => 'قص';
  @override
  String get pasteButtonLabel => 'لصق';
  @override
  String get selectAllButtonLabel => 'تحديد الكل';
  @override
  String get shareButtonLabel => 'مشاركة';
}

class _Arabic extends DefaultMaterialLocalizations {
  const _Arabic();

  @override
  String get backButtonTooltip => 'رجوع';
  @override
  String get closeButtonTooltip => 'إغلاق';
  @override
  String get closeButtonLabel => 'إغلاق';
  @override
  String get cancelButtonLabel => 'إلغاء';
  @override
  String get okButtonLabel => 'تم';
  @override
  String get copyButtonLabel => 'نسخ';
  @override
  String get cutButtonLabel => 'قص';
  @override
  String get pasteButtonLabel => 'لصق';
  @override
  String get selectAllButtonLabel => 'تحديد الكل';
  @override
  String get shareButtonLabel => 'مشاركة';
  @override
  String get moreButtonTooltip => 'المزيد';
  @override
  String get showMenuTooltip => 'عرض القائمة';
  @override
  String get popupMenuLabel => 'قائمة';
  @override
  String get dialogLabel => 'نافذة';
  @override
  String get alertDialogLabel => 'تنبيه';
  @override
  String get bottomSheetLabel => 'لوحة سفلية';
  @override
  String get modalBarrierDismissLabel => 'إغلاق';
  @override
  String get scrimLabel => 'إغلاق';
  @override
  String scrimOnTapHint(String modalRouteContentName) => 'إغلاق $modalRouteContentName';
  @override
  String tabLabel({required int tabIndex, required int tabCount}) => 'علامة تبويب $tabIndex من $tabCount';
  @override
  String get menuDismissLabel => 'إغلاق القائمة';
  @override
  String get refreshIndicatorSemanticLabel => 'تحديث';
  @override
  String remainingTextFieldCharacterCount(int remaining) => 'الأحرف المتبقية: $remaining';
  @override
  String get licensesPageTitle => 'التراخيص';
  @override
  String licensesPackageDetailText(int licenseCount) => 'التراخيص: $licenseCount';
}
