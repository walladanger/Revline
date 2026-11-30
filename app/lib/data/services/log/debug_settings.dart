import '../../repositories/settings_repository.dart';
import 'debug_log.dart';

/// Applies Settings → Debug log (level and size limit) to [log] now and on
/// every later change.
void bindDebugSettings(SettingsRepository settings, DebugLog log) {
  void apply() {
    if (log.level != settings.debugLevel) log.setLevel(settings.debugLevel); // logs the change
    log.setCap(settings.debugCapMb << 20);
  }

  apply();
  settings.addListener(apply);
}
