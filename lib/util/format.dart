import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

String formatDateTime(BuildContext context, DateTime t) {
  final loc = Localizations.localeOf(context).toString();
  return DateFormat.MMMd(loc).add_Hm().format(t);
}

String formatDate(BuildContext context, DateTime t) {
  final loc = Localizations.localeOf(context).toString();
  return DateFormat.yMMMd(loc).format(t);
}

String formatTime(BuildContext context, DateTime t) {
  final loc = Localizations.localeOf(context).toString();
  return DateFormat.Hm(loc).format(t);
}
