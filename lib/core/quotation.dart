import 'dart:math' as math;
import 'calc.dart';

/// One line of the bill of materials.
class QuoteBomItem {
  final int slNo;
  final String component, specification, make, qty;
  const QuoteBomItem(this.slNo, this.component, this.specification, this.make, this.qty);
}

class MonthPoint {
  final String label;
  final double solarKwh, usageKwh;
  const MonthPoint(this.label, this.solarKwh, this.usageKwh);
}

class YearPoint {
  final int year;
  final double solarKwh, usageKwh, cumulativeSavings;
  const YearPoint(this.year, this.solarKwh, this.usageKwh, this.cumulativeSavings);
}

class PayStage {
  final String stage, description;
  final int pct;
  final double amount;
  const PayStage(this.stage, this.description, this.pct, this.amount);
}

/// Everything that goes into a quotation. Quick Estimator, Give a Quotation and the Estimator tab all
/// fill this same object, so the PDF and the Word file come out identical from every entry point.
class QuotationInput {
  String quoteNumber, dateLabel;
  String plantTitle, customerName, customerMobile, sitePlace, usc;
  String consumerCategory; // Residential | Commercial | Industrial
  String moduleStandard; // DCR | Non-DCR
  String systemType; // On-Grid | Hybrid | Off-Grid
  String phaseType; // 1-Phase | 3-Phase
  int panelWp;
  int panelCount;
  double ratePerKw; // rupees per kW, before GST
  double gstPercent;
  bool subsidy;
  double monthlyUnits; // average monthly use of the customer
  double tariff; // rupees per unit
  double yieldPerKwDay; // kWh per kWp per day
  double degradationPct, escalationPct, omPct;
  List<double>? monthlyYield; // optional kWh/kWp/day for Jan..Dec
  List<double>? monthlyUsage; // optional units for Jan..Dec
  String preparedBy, preparedByRole, preparedByMobile;

  QuotationInput({
    this.quoteNumber = '',
    this.dateLabel = '',
    this.plantTitle = '',
    this.customerName = '',
    this.customerMobile = '',
    this.sitePlace = '',
    this.usc = '',
    this.consumerCategory = 'Residential',
    this.moduleStandard = 'DCR',
    this.systemType = 'On-Grid',
    this.phaseType = '1-Phase',
    this.panelWp = 540,
    this.panelCount = 6,
    this.ratePerKw = 55000,
    this.gstPercent = 8.9,
    this.subsidy = true,
    this.monthlyUnits = 400,
    this.tariff = 7.5,
    this.yieldPerKwDay = 4.0,
    this.degradationPct = 0.5,
    this.escalationPct = 3,
    this.omPct = 0,
    this.monthlyYield,
    this.monthlyUsage,
    this.preparedBy = '',
    this.preparedByRole = '',
    this.preparedByMobile = '',
  });

  double get capacityKwp => panelCount * panelWp / 1000.0;

  Map<String, dynamic> toJson() => {
        'quoteNumber': quoteNumber, 'dateLabel': dateLabel, 'plantTitle': plantTitle, 'customerName': customerName,
        'customerMobile': customerMobile, 'sitePlace': sitePlace, 'usc': usc, 'consumerCategory': consumerCategory,
        'moduleStandard': moduleStandard, 'systemType': systemType, 'phaseType': phaseType, 'panelWp': panelWp,
        'panelCount': panelCount, 'ratePerKw': ratePerKw, 'gstPercent': gstPercent, 'subsidy': subsidy,
        'monthlyUnits': monthlyUnits, 'tariff': tariff, 'yieldPerKwDay': yieldPerKwDay, 'degradationPct': degradationPct,
        'escalationPct': escalationPct, 'omPct': omPct, 'monthlyYield': monthlyYield, 'monthlyUsage': monthlyUsage,
        'preparedBy': preparedBy, 'preparedByRole': preparedByRole, 'preparedByMobile': preparedByMobile,
      };

  factory QuotationInput.fromJson(Map<String, dynamic> j) {
    final d = QuotationInput();
    String t(String k, String def) => (j[k] as String?) ?? def;
    double n(String k, double def) => (j[k] is num) ? (j[k] as num).toDouble() : def;
    List<double>? l(String k) {
      final v = j[k];
      if (v is List && v.length == 12) return [for (final e in v) (e as num).toDouble()];
      return null;
    }

    return QuotationInput(
      quoteNumber: t('quoteNumber', ''),
      dateLabel: t('dateLabel', ''),
      plantTitle: t('plantTitle', ''),
      customerName: t('customerName', ''),
      customerMobile: t('customerMobile', ''),
      sitePlace: t('sitePlace', ''),
      usc: t('usc', ''),
      consumerCategory: t('consumerCategory', d.consumerCategory),
      moduleStandard: t('moduleStandard', d.moduleStandard),
      systemType: t('systemType', d.systemType),
      phaseType: t('phaseType', d.phaseType),
      panelWp: (j['panelWp'] is num) ? (j['panelWp'] as num).toInt() : d.panelWp,
      panelCount: (j['panelCount'] is num) ? (j['panelCount'] as num).toInt() : d.panelCount,
      ratePerKw: n('ratePerKw', d.ratePerKw),
      gstPercent: n('gstPercent', d.gstPercent),
      subsidy: (j['subsidy'] as bool?) ?? true,
      monthlyUnits: n('monthlyUnits', d.monthlyUnits),
      tariff: n('tariff', d.tariff),
      yieldPerKwDay: n('yieldPerKwDay', d.yieldPerKwDay),
      degradationPct: n('degradationPct', d.degradationPct),
      escalationPct: n('escalationPct', d.escalationPct),
      omPct: n('omPct', d.omPct),
      monthlyYield: l('monthlyYield'),
      monthlyUsage: l('monthlyUsage'),
      preparedBy: t('preparedBy', ''),
      preparedByRole: t('preparedByRole', ''),
      preparedByMobile: t('preparedByMobile', ''),
    );
  }

  QuotationInput copy() => QuotationInput.fromJson(toJson());
}

const List<String> kMonthShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const List<int> _kDays = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
// Typical Indian seasonal shape when no location data is available.
const List<double> _kSolarShape = [0.92, 1.00, 1.12, 1.16, 1.15, 0.94, 0.84, 0.86, 0.96, 1.02, 0.99, 0.94];
const List<double> _kUsageShape = [0.86, 0.90, 1.04, 1.16, 1.24, 1.14, 0.96, 0.94, 0.98, 0.96, 0.92, 0.90];

String kwText(double kw) => kw == kw.roundToDouble() ? kw.toStringAsFixed(0) : trimNum(kw);

String trimNum(double v) {
  final t = v.toStringAsFixed(2);
  return t.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

String defaultPlantTitle(double kwp, String standard, String systemType) =>
    '${kwText(kwp)} kW $standard $systemType Rooftop Solar Plant';

/// Typical rate per kW (before GST) used as the starting value in forms.
double defaultRatePerKw(double kwp, String standard, String systemType) {
  var base = standard.toUpperCase() == 'DCR' ? 62000.0 : 51000.0;
  if (kwp >= 10) {
    base -= 7000;
  } else if (kwp >= 5) {
    base -= 4000;
  }
  if (systemType == 'Hybrid') base += 24000;
  if (systemType == 'Off-Grid') base += 28000;
  return base;
}

/// The finished numbers behind a quotation. Money and generation come from the same
/// [calculate] engine the Estimator tab uses, so the figures match what is on screen.
class Quotation {
  final QuotationInput i;
  final EstimateResult est;
  final double capacityKwp;
  final double basicCost, gstAmount, grossCost, subsidy, netPayable;
  final double dailyGen, monthlyGen, annualGen, annualSavings;
  final double? payback;
  final List<QuoteBomItem> bom;
  final List<MonthPoint> monthly;
  final List<YearPoint> yearly;
  final List<PayStage> stages;

  const Quotation._({
    required this.i,
    required this.est,
    required this.capacityKwp,
    required this.basicCost,
    required this.gstAmount,
    required this.grossCost,
    required this.subsidy,
    required this.netPayable,
    required this.dailyGen,
    required this.monthlyGen,
    required this.annualGen,
    required this.annualSavings,
    required this.payback,
    required this.bom,
    required this.monthly,
    required this.yearly,
    required this.stages,
  });

  factory Quotation.build(QuotationInput i) {
    final gst = i.gstPercent / 100;
    final e = EstimateInput(
      mode: 'units',
      monthlyUnits: i.monthlyUnits,
      tariff: i.tariff,
      coverage: 100,
      yieldPerKwDay: i.yieldPerKwDay,
      panelWp: i.panelWp.toDouble(),
      costPerKw: i.ratePerKw * (1 + gst),
      category: i.consumerCategory.toLowerCase() == 'residential' ? 'residential' : 'commercial',
      subsidy: i.subsidy && i.moduleStandard.toUpperCase() == 'DCR',
      degradation: i.degradationPct,
      escalation: i.escalationPct,
      years: 25,
      omPct: i.omPct,
      panelsOverride: math.max(1, i.panelCount),
    );
    final r = calculate(e);
    final kw = r.kw;
    final basic = (kw * i.ratePerKw).roundToDouble();
    final gstAmt = (basic * gst).roundToDouble();
    final gross = basic + gstAmt;
    final sub = r.subsidy.roundToDouble();
    final net = math.max(0.0, gross - sub);

    // month by month
    final annualGen = r.gen1;
    final yield12 = i.monthlyYield;
    final solarW = [
      for (var m = 0; m < 12; m++) yield12 != null ? math.max(0.01, yield12[m]) * _kDays[m] : _kSolarShape[m] * _kDays[m]
    ];
    final solarSum = solarW.fold(0.0, (a, b) => a + b);
    final annualUse = i.monthlyUnits * 12;
    final use12 = i.monthlyUsage;
    final usageW = [for (var m = 0; m < 12; m++) use12 != null ? math.max(0.0, use12[m]) : _kUsageShape[m]];
    final usageSum = usageW.fold(0.0, (a, b) => a + b);
    final monthly = [
      for (var m = 0; m < 12; m++)
        MonthPoint(
          kMonthShort[m],
          (annualGen * solarW[m] / solarSum).roundToDouble(),
          (use12 != null ? usageW[m] : annualUse * usageW[m] / usageSum).roundToDouble(),
        )
    ];
    final yearly = [
      for (final y in r.series) YearPoint(y.year, y.generation.roundToDouble(), annualUse.roundToDouble(), y.cumulative.roundToDouble())
    ];

    final stages = <PayStage>[
      PayStage('Stage 1', 'Booking advance along with purchase order and portal registration', 20, gross * .20),
      PayStage('Stage 2', 'Before dispatch of solar modules, inverter and GI structure', 60, gross * .60),
      PayStage('Stage 3', 'On mechanical and electrical installation completion at site', 15, gross * .15),
      PayStage('Stage 4', 'After bi-directional net-meter synchronization and handover', 5, gross * .05),
    ];

    return Quotation._(
      i: i,
      est: r,
      capacityKwp: kw,
      basicCost: basic,
      gstAmount: gstAmt,
      grossCost: gross,
      subsidy: sub,
      netPayable: net,
      dailyGen: annualGen / 365,
      monthlyGen: annualGen / 12,
      annualGen: annualGen,
      annualSavings: r.year1Saving,
      payback: r.paybackYears ?? (net > 0 && r.year1Saving > 0 ? net / r.year1Saving : null),
      bom: buildQuoteBom(kw, i.panelCount, i.panelWp, i.moduleStandard, i.phaseType),
      monthly: monthly,
      yearly: yearly,
      stages: stages,
    );
  }

  String get title => i.plantTitle.isEmpty ? defaultPlantTitle(capacityKwp, i.moduleStandard, i.systemType) : i.plantTitle;

  /// "Plant title | place | mobile": printed at the top of every page.
  String get headline {
    final parts = [title, if (i.sitePlace.isNotEmpty) i.sitePlace, if (i.customerMobile.isNotEmpty) i.customerMobile];
    return parts.join('  |  ');
  }

  String get fileBase {
    final c = i.customerName.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    final n = i.quoteNumber.isEmpty ? 'Quotation' : i.quoteNumber;
    return '${n}_${c.isEmpty ? 'GenSolar' : c}_${kwText(capacityKwp)}kW';
  }
}

/// The 14-item standard bill of materials.
List<QuoteBomItem> buildQuoteBom(double kw, int panels, int panelWp, String standard, String phase) {
  final k = kwText(kw);
  return [
    QuoteBomItem(1, 'Solar PV Modules (${standard.toUpperCase()})', '${panelWp}Wp Mono PERC / N-Type TOPCon Bifacial Half-Cut, ALMM listed', 'Premier / Waaree', '$panels Nos'),
    QuoteBomItem(2, 'Grid-Tie Solar Inverter', '$k kW $phase, Dual MPPT, IP65, Wi-Fi remote monitoring', 'Polycab / Solis / Growatt', '1 No'),
    const QuoteBomItem(3, 'Module Mounting Structure (MMS)', 'Hot-dip galvanized GI elevated structure, 6x8 south-facing, wind tested', 'Gen Solar / Apollo GI', '1 Set'),
    const QuoteBomItem(4, 'AC Distribution Box (ACDB)', 'IP65 polycarbonate enclosure with MCB, Type-II SPD and isolator', 'L&T / Schneider / Havells', '1 No'),
    const QuoteBomItem(5, 'DC Distribution Box (DCDB)', 'IP65 box with 1000V DC fuse, Type-II DC SPD and isolator', 'Phoenix / Elmex / Sibass', '1 No'),
    const QuoteBomItem(6, 'DC Solar Cable (4 sq.mm)', 'TUV certified UV-resistant double insulated copper cable (red/black)', 'Polycab / Finolex', 'As required'),
    const QuoteBomItem(7, 'AC Armoured / Flexible Cable', 'ISI marked FRLS copper / aluminium cable from inverter to ACDB / meter', 'Polycab / RR Kabel', 'As required'),
    const QuoteBomItem(8, 'Earthing Kit (AC, DC and LA)', '3 Nos chemical copper-bonded earthing electrodes with backfill compound', 'True Power / Ashlok', '3 Sets'),
    const QuoteBomItem(9, 'Lightning Arrestor (LA)', 'ESE / conventional copper spike lightning protection system', 'JMV / True Power', '1 Set'),
    const QuoteBomItem(10, 'MC4 Connectors and Lugs', 'IP68 weatherproof solar DC connectors, cable ties and ferrule kit', 'Elmex / Multi-Contact', '1 Lot'),
    const QuoteBomItem(11, 'Conduit Pipes and Cable Trays', 'UV-stabilized PVC conduits, saddles, flexible pipes and junction boxes', 'Sudhakar / Precision', '1 Lot'),
    const QuoteBomItem(12, 'Fasteners and Anchoring Hardware', 'SS-304 stainless steel bolts, anchor fasteners and waterproofing sealant', 'Hilti / Fischer', '1 Lot'),
    const QuoteBomItem(13, 'Bi-Directional Net Meter', 'DISCOM approved smart net meter with calibration and test certificate', 'L&T / Genus / Secure', '1 No'),
    const QuoteBomItem(14, 'Installation, Liaison and Commissioning', 'Complete EPC execution, DISCOM net-metering, CEIG and PM Surya Ghar portal', 'Gen Solar EPC Team', '1 Job'),
  ];
}

/// Quotation inputs from an Estimator result (the numbers stay identical to what is on screen).
QuotationInput quotationFromEstimate({
  required EstimateInput e,
  required EstimateResult r,
  String quoteNumber = '',
  String customerName = '',
  String customerMobile = '',
  String sitePlace = '',
  String usc = '',
  String plantTitle = '',
  double gstPercent = 8.9,
  List<double>? monthlyYield,
  String preparedBy = '',
  String preparedByRole = '',
  String preparedByMobile = '',
}) {
  final now = DateTime.now();
  final std = e.dcr ? 'DCR' : 'Non-DCR';
  final sys = const ['On-Grid', 'Hybrid', 'Off-Grid'][e.sys.clamp(0, 2)];
  final cat = e.category == 'residential' ? 'Residential' : 'Commercial';
  final phase = r.kw > 5 ? '3-Phase' : '1-Phase';
  return QuotationInput(
    quoteNumber: quoteNumber,
    dateLabel: '${now.day.toString().padLeft(2, '0')} ${kMonthShort[now.month - 1]} ${now.year}',
    plantTitle: plantTitle.isNotEmpty ? plantTitle : defaultPlantTitle(r.kw, std, sys),
    customerName: customerName,
    customerMobile: customerMobile,
    sitePlace: sitePlace,
    usc: usc,
    consumerCategory: cat,
    moduleStandard: std,
    systemType: sys,
    phaseType: phase,
    panelWp: r.panelWp.round(),
    panelCount: r.panels,
    ratePerKw: e.costPerKw / (1 + gstPercent / 100),
    gstPercent: gstPercent,
    subsidy: e.subsidy,
    monthlyUnits: r.monthlyUnits,
    tariff: e.tariff,
    yieldPerKwDay: e.yieldPerKwDay,
    degradationPct: e.degradation,
    escalationPct: e.escalation,
    omPct: e.omPct,
    monthlyYield: monthlyYield,
    preparedBy: preparedBy,
    preparedByRole: preparedByRole,
    preparedByMobile: preparedByMobile,
  );
}
