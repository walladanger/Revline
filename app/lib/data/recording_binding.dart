import 'models/record_set.dart';
import 'repositories/settings_repository.dart';
import 'repositories/vehicle_repository.dart';

/// Keeps the vehicle's recording behaviour in step with Settings → Data
/// logging & diagnostics, now and whenever a setting changes.
void bindRecording(SettingsRepository settings, VehicleRepository vehicle) {
  void apply() => vehicle
    ..autoStopRecording = settings.autoStopRecording
    ..slowPerCycle = settings.slowPerCycle
    ..voltEvery = Duration(seconds: settings.voltEverySec)
    ..staleAfter = Duration(seconds: settings.staleAfterSec)
    ..thresholds = settings.qualityThresholds
    ..csvQualityCols = settings.csvQualityCols
    ..stopAfter = settings.stopAfterMin == 0 ? null : Duration(minutes: settings.stopAfterMin)
    ..readAtStart = settings.readAtStart
    ..startWhenMoving = settings.startWhenMoving
    ..onAutoStart = () => vehicle.startLog(
          pidsForSet(
            settings.recordDefault,
            supported: vehicle.supported,
            gaugePids: [for (final g in settings.slots) g.pid],
            savedPids: settings.savedPids,
          ),
          settings.unitsHelper,
          system: settings.includeSystemData,
        );
  apply();
  settings.addListener(apply);
}
