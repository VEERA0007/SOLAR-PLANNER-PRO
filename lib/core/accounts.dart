/// Who can sign in, and what each person sees.
///
/// Built-in demo accounts live in [kAccounts]. Additional Customers, Employees,
/// and Admin records created inside the Admin Portal (or synced from the
/// standalone server `/api/local-directory`) are registered via
/// [setDynamicAccounts] and checked alongside [kAccounts].

enum UserRole { customer, employee, admin }

class Account {
  final String id;
  final UserRole role;
  final String mobile;
  final String otp;
  final bool active;
  final String name;
  final String designation;
  final String email;
  final String employeeId;
  final String department;
  final String branch;
  final String reportingTo;
  final String joined;
  final String emergencyContact;
  final bool canSetOffice;

  // Customer record (shown read-only in the customer profile)
  final String usc;
  final String address;
  final String pin;

  // Optional single-plant assignment for Customers (managed by Admin Portal)
  final String assignedPlantName;
  final String assignedInverterBrand;
  final String assignedInverterSerial;
  final double? assignedCapacityKw;
  /// Empty list means all employee modules are enabled (default backwards-compatible).
  final List<String> allowedModules;

  bool hasModule(String key) => allowedModules.isEmpty || allowedModules.contains(key);

  const Account({
    this.id = '',
    required this.role,
    required this.mobile,
    required this.otp,
    this.active = true,
    this.name = '',
    this.designation = '',
    this.email = '',
    this.employeeId = '',
    this.department = '',
    this.branch = '',
    this.reportingTo = '',
    this.joined = '',
    this.emergencyContact = '',
    this.canSetOffice = false,
    this.usc = '',
    this.address = '',
    this.pin = '',
    this.assignedPlantName = '',
    this.assignedInverterBrand = '',
    this.assignedInverterSerial = '',
    this.assignedCapacityKw,
    this.allowedModules = const [],
  });

  Account copyWith({
    String? id,
    UserRole? role,
    String? mobile,
    String? otp,
    bool? active,
    String? name,
    String? designation,
    String? email,
    String? employeeId,
    String? department,
    String? branch,
    String? reportingTo,
    String? joined,
    String? emergencyContact,
    bool? canSetOffice,
    String? usc,
    String? address,
    String? pin,
    String? assignedPlantName,
    String? assignedInverterBrand,
    String? assignedInverterSerial,
    double? assignedCapacityKw,
    List<String>? allowedModules,
  }) =>
      Account(
        id: id ?? this.id,
        role: role ?? this.role,
        mobile: mobile ?? this.mobile,
        otp: otp ?? this.otp,
        active: active ?? this.active,
        name: name ?? this.name,
        designation: designation ?? this.designation,
        email: email ?? this.email,
        employeeId: employeeId ?? this.employeeId,
        department: department ?? this.department,
        branch: branch ?? this.branch,
        reportingTo: reportingTo ?? this.reportingTo,
        joined: joined ?? this.joined,
        emergencyContact: emergencyContact ?? this.emergencyContact,
        canSetOffice: canSetOffice ?? this.canSetOffice,
        usc: usc ?? this.usc,
        address: address ?? this.address,
        pin: pin ?? this.pin,
        assignedPlantName: assignedPlantName ?? this.assignedPlantName,
        assignedInverterBrand: assignedInverterBrand ?? this.assignedInverterBrand,
        assignedInverterSerial: assignedInverterSerial ?? this.assignedInverterSerial,
        assignedCapacityKw: assignedCapacityKw ?? this.assignedCapacityKw,
        allowedModules: allowedModules ?? this.allowedModules,
      );

  Map<String, dynamic> toJson() => {
        'id': id.isNotEmpty ? id : '${role.name}_$mobile',
        'role': role.name,
        'mobile': mobile,
        'otp': otp,
        'pinCode': otp,
        'active': active,
        'name': name,
        'designation': designation,
        'email': email,
        'employeeId': employeeId,
        'department': department,
        'branch': branch,
        'reportingTo': reportingTo,
        'joined': joined,
        'emergencyContact': emergencyContact,
        'canSetOffice': canSetOffice,
        'usc': usc,
        'address': address,
        'pin': pin,
        'assignedPlantName': assignedPlantName,
        'assignedInverterBrand': assignedInverterBrand,
        'assignedInverterSerial': assignedInverterSerial,
        if (assignedCapacityKw != null) 'assignedCapacityKw': assignedCapacityKw,
        if (allowedModules.isNotEmpty) 'allowedModules': allowedModules,
      };

  factory Account.fromJson(Map<String, dynamic> j) {
    final roleStr = (j['role'] ?? 'customer').toString().toLowerCase().trim();
    final role = roleStr == 'admin'
        ? UserRole.admin
        : (roleStr == 'employee' ? UserRole.employee : UserRole.customer);
    final mobile = normalizeMobile((j['mobile'] ?? j['phone'] ?? '').toString());
    final otp = onlyDigits((j['otp'] ?? j['pinCode'] ?? j['passcode'] ?? '').toString());
    return Account(
      id: (j['id'] ?? '${role.name}_$mobile').toString(),
      role: role,
      mobile: mobile,
      otp: otp,
      active: (j['active'] as bool?) ?? (j['isActive'] as bool?) ?? true,
      name: (j['name'] ?? '').toString(),
      designation: (j['designation'] ?? '').toString(),
      email: (j['email'] ?? '').toString(),
      employeeId: (j['employeeId'] ?? '').toString(),
      department: (j['department'] ?? '').toString(),
      branch: (j['branch'] ?? '').toString(),
      reportingTo: (j['reportingTo'] ?? '').toString(),
      joined: (j['joined'] ?? '').toString(),
      emergencyContact: (j['emergencyContact'] ?? '').toString(),
      canSetOffice: (j['canSetOffice'] as bool?) ?? false,
      usc: (j['usc'] ?? j['serviceNumber'] ?? '').toString(),
      address: (j['address'] ?? '').toString(),
      pin: (j['pin'] ?? '').toString(),
      assignedPlantName: (j['assignedPlantName'] ?? '').toString(),
      assignedInverterBrand: (j['assignedInverterBrand'] ?? '').toString(),
      assignedInverterSerial: (j['assignedInverterSerial'] ?? '').toString(),
      assignedCapacityKw: (j['assignedCapacityKw'] as num?)?.toDouble(),
      allowedModules: (j['allowedModules'] is List)
          ? [for (final m in (j['allowedModules'] as List)) m.toString()]
          : const [],
    );
  }
}

/// Configurable Employee work module keys managed in Admin Portal.
const List<(String key, String label)> kEmployeeModules = [
  ('attendance', 'Attendance & Leaves'),
  ('leads', 'Customer Leads'),
  ('quick_estimate', 'Quick Estimator'),
  ('quotation', 'Quotations (PDF / Word)'),
  ('inverters', 'Inverter Fleet'),
  ('estimator', 'Full Solar Estimator'),
  ('service', 'O&M Service Tools'),
];

/// Built-in Super Admin account (unlocked via 5-tap logo or Admin Portal button).
const Account kDefaultAdminAccount = Account(
  id: 'admin_master',
  role: UserRole.admin,
  mobile: '9999999999',
  otp: '202600',
  name: 'Solar Planner Pro Admin',
  designation: 'System Administrator',
  department: 'Administration',
  canSetOffice: true,
);

const List<Account> kAccounts = [
  Account(
    id: 'cust_default',
    role: UserRole.customer,
    mobile: '9052840543',
    otp: '121026',
    name: 'Solar Customer',
  ),
  Account(
    id: 'emp_default',
    role: UserRole.employee,
    mobile: '9533334645',
    otp: '012027',
    name: 'Solar Manager',
    designation: 'Solar Manager',
    email: 'testing@gmail.com',
    department: 'Solar EPC & O&M',
    canSetOffice: true,
  ),
];

List<Account> _dynamicAccounts = const [];

/// Registers accounts loaded from [AdminDirectoryStore] or the standalone server.
void setDynamicAccounts(List<Account> list) {
  _dynamicAccounts = List.unmodifiable(list);
}

/// All currently active & inactive registered accounts (dynamic entries override built-ins by mobile).
List<Account> get allRegisteredAccounts {
  final byMobile = <String, Account>{};
  for (final a in kAccounts) {
    byMobile[a.mobile] = a;
  }
  byMobile[kDefaultAdminAccount.mobile] = kDefaultAdminAccount;
  for (final a in _dynamicAccounts) {
    if (a.mobile.length == 10) byMobile[a.mobile] = a;
  }
  return byMobile.values.toList(growable: false);
}

/// Designations from the top of the company down. The row whose title equals the signed-in
/// employee's designation is highlighted as "You".
const List<String> kHierarchy = [
  'Managing Director',
  'Director - Operations',
  'General Manager - Solar EPC & O&M',
  'Regional Manager',
  'Solar Manager',
  'Senior Engineer / Executive',
  'Site Engineer / O&M Technician',
];

/// Office centre used for "Office Check In" (50 m radius). Leave null until the real
/// office position is set: a signed-in manager can set it from the Attendance screen.
const double? kOfficeLat = null;
const double? kOfficeLng = null;
const double kOfficeRadiusM = 50;

String onlyDigits(String v) => v.replaceAll(RegExp(r'\D'), '');

/// The 10-digit mobile number, whether typed with +91 / 0 or not.
String normalizeMobile(String v) {
  var d = onlyDigits(v);
  if (d.length == 12 && d.startsWith('91')) d = d.substring(2);
  if (d.length == 11 && d.startsWith('0')) d = d.substring(1);
  return d;
}

Account? accountFor(String mobile) {
  final m = normalizeMobile(mobile);
  for (final a in _dynamicAccounts) {
    if (a.mobile == m) return a;
  }
  for (final a in kAccounts) {
    if (a.mobile == m) return a;
  }
  if (kDefaultAdminAccount.mobile == m) return kDefaultAdminAccount;
  return null;
}

/// Returns the account when the mobile + OTP pair is valid and active, otherwise null.
Account? verifyLogin(String mobile, String otp) {
  final a = accountFor(mobile);
  if (a == null || !a.active) return null;
  return a.otp == onlyDigits(otp) ? a : null;
}
