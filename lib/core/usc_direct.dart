import 'backend_service.dart';
import 'usc.dart';

/// Live USC lookup (both LT and HT 11kV/33kV) using the standalone API server
/// when configured, with automatic fallback to direct native DISCOM portal fetches.
/// Never invents data.
class DirectUscSource implements UscSource {
  final String Function()? backendUrlProvider;

  const DirectUscSource({this.backendUrlProvider});

  /// TGSPDCL (both LT and HT) shows a security captcha; other DISCOMs do not.
  @override
  bool needsCaptcha(UscDiscom discom) => discom.code == 'TGSPDCL';

  @override
  Future<UscRecord> fetch({
    required String usc,
    required UscDiscom discom,
    String? captcha,
    String? captchaId,
  }) async {
    final baseUrl = backendUrlProvider?.call() ?? '';
    final isHt = isHtUscCode(usc);
    final res = await BackendService.fetchUscBill(
      rawBaseUrl: baseUrl,
      usc: usc,
      stateId: discom.region.label.toLowerCase(),
      discomId: discom.code,
      category: isHt ? 'industrial' : 'residential',
      connectionType: isHt ? 'HT' : 'LT',
      captchaId: captchaId,
      captchaAnswer: captcha,
    );
    final challenge = res.captchaChallenge;
    if (res.needsCaptcha && challenge != null) {
      throw UscCaptchaRequired(
        res.message ?? challenge.hint,
        captchaId: challenge.captchaId,
        image: challenge.imageDataUri,
      );
    }
    if (res.needsMobile) {
      throw UscException(
        res.message ??
            '${discom.code} requires the 10-digit mobile number linked to this USC.',
      );
    }
    if (!res.ok && res.history.isEmpty && res.avgMonthlyUnits <= 0 && res.avgMonthlyBill <= 0) {
      throw UscException(res.error ?? res.message ?? 'Could not fetch bill for USC $usc.');
    }

    final months = <UscMonth>[
      for (final h in res.history)
        UscMonth(month: h.month, units: h.units, bill: h.amount, onPortal: true),
    ];
    if (months.isEmpty) {
      months.add(UscMonth(
        month: res.billDate.isNotEmpty ? res.billDate : 'Latest',
        units: res.avgMonthlyUnits,
        bill: res.avgMonthlyBill,
        onPortal: true,
        present: true,
      ));
    }

    BillDetail? detail;
    if (res.billNo.isNotEmpty ||
        res.meterNo.isNotEmpty ||
        res.billDate.isNotEmpty ||
        res.dueDate.isNotEmpty ||
        res.contractedDemandKva != null) {
      final loadLabel = res.isHt
          ? [
              if (res.voltageLevel.isNotEmpty) res.voltageLevel,
              if (res.contractedDemandKva != null)
                'CMD ${res.contractedDemandKva!.toStringAsFixed(0)} kVA',
              if (res.recordedDemandKva != null)
                'MD ${res.recordedDemandKva!.toStringAsFixed(1)} kVA',
              if (res.powerFactor != null) 'PF ${res.powerFactor!.toStringAsFixed(2)}',
            ].join(' · ')
          : [
              if (res.contractedLoadKw != null && res.contractedLoadKw! > 0)
                '${res.contractedLoadKw!.toStringAsFixed(1)} kW',
              if (res.phaseType.isNotEmpty) res.phaseType,
            ].join(' · ');

      detail = BillDetail(
        billNo: res.billNo,
        ero: res.eroName,
        meterNo: res.meterNo,
        category: res.tariffCategory.isNotEmpty
            ? res.tariffCategory
            : (res.isHt ? 'HT (${res.voltageLevel.isNotEmpty ? res.voltageLevel : "11kV/33kV"})' : 'LT'),
        loadPhase: loadLabel,
        billDate: res.billDate,
        dueDate: res.dueDate,
        billUnits: res.avgMonthlyUnits,
        billAmount: res.avgMonthlyBill,
        totalPayable: res.avgMonthlyBill,
      );
    }

    return UscRecord(
      usc: res.usc.isNotEmpty ? res.usc : usc,
      discom: discom,
      consumerName: res.consumerName,
      address: res.address,
      fetchedAt: DateTime.now(),
      months: months,
      bill: detail,
      connectionType: res.connectionType,
      voltageLevel: res.voltageLevel,
      contractedDemandKva: res.contractedDemandKva,
      recordedDemandKva: res.recordedDemandKva,
      powerFactor: res.powerFactor,
    );
  }
}
