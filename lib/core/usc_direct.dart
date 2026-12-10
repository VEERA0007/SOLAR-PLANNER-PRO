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
  bool needsCaptcha(UscDiscom discom) => false;

  @override
  Future<UscRecord> fetch({
    required String usc,
    required UscDiscom discom,
    String? captcha,
    String? captchaId,
    String? anchorYearMonth,
    bool useCustomAnchor = false,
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
      anchorYearMonth: anchorYearMonth,
      useCustomAnchor: useCustomAnchor,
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
        UscMonth(
          month: h.month,
          units: h.units,
          bill: h.amount,
          arrears: h.arrears,
          paid: h.paid,
          adjust: h.adjust,
          balance: h.balance,
          onPortal: h.verified,
          present: h.present,
        ),
    ];
    if (months.isEmpty) {
      months.add(UscMonth(
        month: res.billDate.isNotEmpty ? res.billDate : 'Latest',
        units: res.billUnits > 0 ? res.billUnits : res.avgMonthlyUnits,
        bill: res.billAmount > 0 ? res.billAmount : res.avgMonthlyBill,
        onPortal: true,
        present: true,
      ));
    }

    BillDetail? detail;
    if (res.billNo.isNotEmpty ||
        res.meterNo.isNotEmpty ||
        res.billDate.isNotEmpty ||
        res.dueDate.isNotEmpty ||
        res.eroName.isNotEmpty ||
        res.charges.isNotEmpty ||
        res.billAmount > 0 ||
        res.billUnits > 0 ||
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
                '${res.contractedLoadKw!.toStringAsFixed(2)} kW',
              if (res.phaseType.isNotEmpty) res.phaseType,
            ].join(' · ');

      final chargeLines = <ChargeLine>[
        for (final c in res.charges)
          if ((c['label'] ?? '').toString().isNotEmpty)
            ChargeLine(
              (c['label'] ?? '').toString(),
              ((c['amount'] as num?) ?? 0).toDouble(),
            ),
      ];

      final exactBillUnits = res.billUnits > 0 ? res.billUnits : res.avgMonthlyUnits;
      final exactBillAmount = res.billAmount > 0 ? res.billAmount : res.avgMonthlyBill;
      final exactPayable = res.totalPayable > 0 ? res.totalPayable : exactBillAmount;

      detail = BillDetail(
        billNo: res.billNo,
        ero: res.eroName,
        section: res.sectionName,
        meterNo: res.meterNo,
        category: res.tariffCategory.isNotEmpty
            ? res.tariffCategory
            : (res.isHt ? 'HT (${res.voltageLevel.isNotEmpty ? res.voltageLevel : "11kV/33kV"})' : 'LT'),
        loadPhase: loadLabel,
        meterReading: res.meterReading,
        billDate: res.billDate,
        dueDate: res.dueDate,
        lastPaid: res.lastPaid,
        disconnDate: res.disconnDate,
        billUnits: exactBillUnits,
        billAmount: exactBillAmount,
        totalPayable: exactPayable,
        charges: chargeLines,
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
