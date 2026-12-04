import 'package:flutter/foundation.dart';

/// One measured loading time, shown in Réglages → Performances.
class PerfEntry {
  const PerfEntry(this.duration, this.detail);

  final Duration duration;

  /// Where the data came from (« copie enregistrée », « fournisseur »…).
  final String detail;
}

/// Last loading time of each part of the app (start, groups, one group,
/// search index), so a slowness can be named and a gain can be seen on the
/// device itself. In memory only.
class PerfLog {
  PerfLog._();

  static final ValueNotifier<Map<String, PerfEntry>> entries =
      ValueNotifier(const {});

  static void record(String label, Duration duration, [String detail = '']) {
    entries.value = {...entries.value, label: PerfEntry(duration, detail)};
  }
}
