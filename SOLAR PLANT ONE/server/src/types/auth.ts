import type {
  InverterBrandId,
  InverterMeterMode,
  LoggerConnectionMode,
  LoggerConnectivityType,
} from './inverter.ts';

export type UserRole = 'customer' | 'employee';

export type EmployeeModuleKey =
  | 'dashboard'
  | 'inverters'
  | 'alerts'
  | 'estimator'
  | 'crm_leads'
  | 'quotations'
  | 'attendance'
  | 'leaves'
  | 'tour_bills'
  | 'maintenance';

export const ALL_EMPLOYEE_MODULES: EmployeeModuleKey[] = [
  'dashboard',
  'inverters',
  'alerts',
  'estimator',
  'crm_leads',
  'quotations',
  'attendance',
  'leaves',
  'tour_bills',
  'maintenance',
];

export interface AssignedCustomerPlantSpec {
  id: string;
  brand: InverterBrandId;
  plantName: string;
  stationId?: string;
  loggerSerial?: string;
  inverterSerial?: string;
  esimNumber?: string;
  loggerConnectivity?: LoggerConnectivityType;
  loggerConnectionMode?: LoggerConnectionMode;
  loggerEndpointUrl?: string;
  installedCapacityKwp: number;
  exportTariffInr: number;
  meterMode: InverterMeterMode;
  autoSyncMinutes: 0 | 5 | 15 | 30 | 60;
}

export interface ProvisionedCustomerProfile {
  customerName: string;
  mobileNumber: string;
  email?: string;
  city: string;
  state?: string;
  address?: string;
  discomName?: string;
  consumerNumber?: string;
  installationDate?: string;
  systemCapacityKwp?: number;
  inverterModel?: string;
  panelBrand?: string;
  warrantyYears?: number;
  phaseType?: 'Single Phase' | 'Three Phase';
  tariffCategory?: 'Domestic / Residential' | 'Commercial' | 'Industrial' | 'Agricultural';
}

export interface DirectoryCustomerRecord {
  mobileNumber: string;
  displayName: string;
  email?: string;
  city: string;
  state?: string;
  address?: string;
  discomName?: string;
  consumerNumber?: string;
  installationDate?: string;
  panelBrand?: string;
  inverterModel?: string;
  warrantyYears?: number;
  phaseType?: 'Single Phase' | 'Three Phase';
  tariffCategory?: 'Domestic / Residential' | 'Commercial' | 'Industrial' | 'Agricultural';
  active: boolean;
  ticketHash: string;
  pinLast2: string;
  assignedPlant: AssignedCustomerPlantSpec;
  notes?: string;
  ownerId?: string;
  updatedAtIso?: string;
}

export type DirectoryStorageMode = 'hybrid' | 'local' | 'cloud';

export interface DirectoryEmployeeRecord {
  mobileNumber: string;
  employeeId: string;
  fullName: string;
  email?: string;
  designation: string;
  department: string;
  branch: string;
  territory: string;
  reportingManager?: string;
  joiningDate?: string;
  shiftTiming?: string;
  certification?: string;
  allowedModules: EmployeeModuleKey[];
  active: boolean;
  ticketHash: string;
  pinLast2: string;
  notes?: string;
  ownerId?: string;
  updatedAtIso?: string;
  nameUpdatedByEmployeeAt?: string;
}

export interface AppAuthSession {
  role: UserRole;
  mobileNumber: string;
  displayName: string;
  email?: string;
  designation?: string;
  loginMethod: 'mobile_otp';
  loggedInAtIso: string;
  source?: 'cloud_directory' | 'local_directory' | 'starter_fallback';
  ticketHash?: string;
  assignedCustomerProfile?: ProvisionedCustomerProfile;
  assignedPlant?: AssignedCustomerPlantSpec;
  allowedModules?: EmployeeModuleKey[];
}

export interface HierarchyMember {
  level: number;
  designation: string;
  name: string;
  department: string;
  location: string;
  isCurrentUser?: boolean;
  teamCount?: number;
}

export interface EmployeeProfile {
  employeeId: string;
  fullName: string;
  mobileNumber: string;
  email: string;
  designation: string;
  department: string;
  branch: string;
  territory: string;
  joiningDate: string;
  shiftTiming: string;
  reportingManager: string;
  bloodGroup: string;
  emergencyContact: string;
  certification: string;
  photoDataUrl: string | null;
  hierarchy: HierarchyMember[];
}

export interface AttendanceRecord {
  id: string;
  dateKey: string; // YYYY-MM-DD
  checkInTime: string;
  checkOutTime: string | null;
  status: 'present' | 'on_field' | 'half_day' | 'late';
  locationLabel: string;
  workHours: number;
  notes?: string;
  checkInType?: 'office' | 'field_face_verified';
  gpsLat?: number;
  gpsLng?: number;
  distanceFromOfficeM?: number;
  facePhotoDataUrl?: string;
  checkedInAtIso?: string;
}

export interface LeaveRequest {
  id: string;
  leaveType: 'Casual Leave' | 'Sick Leave' | 'Earned Leave' | 'Comp Off';
  fromDate: string;
  toDate: string;
  days: number;
  reason: string;
  status: 'Pending' | 'Approved' | 'Rejected';
  appliedAtIso: string;
}

export interface TourBillRecord {
  id: string;
  tripTitle: string;
  siteLocation: string;
  travelDate: string;
  category: 'Fuel / Bike' | 'Travel / Cab' | 'Hotel / Lodging' | 'Food / Allowance' | 'Site Material';
  distanceKm: number;
  amountInr: number;
  billRef: string;
  status: 'Submitted' | 'Approved' | 'Reimbursed';
  notes?: string;
}

export type LeadStage = 'New' | 'Site Survey' | 'Proposal Sent' | 'Negotiation' | 'Won' | 'Lost';

export interface SolarLead {
  id: string;
  customerName: string;
  mobileNumber: string;
  city: string;
  propertyType: 'Residential' | 'Commercial' | 'Industrial' | 'Agricultural';
  monthlyBillInr: number;
  estimatedKwp: number;
  stage: LeadStage;
  source: 'Field Visit' | 'Referral' | 'Portal Enquiry' | 'Walk-in' | 'Tele-Call';
  followUpDate: string;
  notes: string;
  createdAtIso: string;
}

export interface SolarQuotation {
  id: string;
  quoteNumber: string;
  plantTitle?: string;
  createdAtIso: string;
  validUntilDate: string;
  customerName: string;
  customerMobile: string;
  customerEmail: string;
  siteAddress: string;
  consumerCategory: 'Residential' | 'Commercial' | 'Industrial';
  moduleStandard: 'DCR' | 'Non-DCR';
  systemType: 'On-Grid' | 'Hybrid' | 'Off-Grid';
  capacityKwp: number;
  panelBrand: string;
  panelWattageWp: number;
  panelCount: number;
  inverterBrand: string;
  structureType: string;
  grossCostInr: number;
  subsidyInr: number;
  discountInr: number;
  gstPercent: number;
  netPayableInr: number;
  estimatedAnnualKwh: number;
  estimatedMonthlySavingsInr: number;
  paybackYears: number;
  notes: string;
  preparedByName: string;
  preparedByDesignation: string;
  preparedByMobile: string;
  preparedByEmail: string;
}

export interface QuickEstimatePrefill {
  plantTitle?: string;
  customerName?: string;
  customerMobile?: string;
  siteAddress?: string;
  consumerCategory: 'Residential' | 'Commercial' | 'Industrial';
  moduleStandard: 'DCR' | 'Non-DCR';
  systemType: 'On-Grid' | 'Hybrid' | 'Off-Grid';
  capacityKwp: number;
  panelCount: number;
  grossCostInr: number;
  subsidyInr: number;
  estimatedAnnualKwh: number;
  estimatedMonthlySavingsInr: number;
  paybackYears: number;
}
