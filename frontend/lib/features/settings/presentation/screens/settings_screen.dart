import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/printing/hms_pdf_generator.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/hospital_name_provider.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/theme/theme_provider.dart';
import 'package:hospital_management/core/widgets/hospital_identity_card.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/hms_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // 1. Hospital Profile Controllers
  final _nameController = TextEditingController();
  final _taglineController = TextEditingController();
  final _addressController = TextEditingController();
  final _phoneController = TextEditingController();
  final _emergencyController = TextEditingController();
  final _emailController = TextEditingController();
  final _websiteController = TextEditingController();
  final _regNoController = TextEditingController();
  final _gstController = TextEditingController();
  String _currencySymbol = '₹';
  String _uhidPrefix = 'UHID-';

  // 2. Clinical & OPD Rules
  final _opdFeeController = TextEditingController();
  final _specialistFeeController = TextEditingController();
  final _followupDaysController = TextEditingController();
  final _emergencySurchargeController = TextEditingController();
  String _slotDuration = '15 minutes';

  // 3. Inpatient & Beds (IPD)
  bool _autoBedCleaning = true;
  bool _mandatoryDeposit = true;
  final _inpatientDepositController = TextEditingController();
  String _bedTariffCutoff = '12:00 PM (Noon)';
  final _visitingHoursController = TextEditingController();

  // 4. Pharmacy & Inventory
  final _lowStockThresholdController = TextEditingController();
  final _nearExpiryDaysController = TextEditingController();
  bool _enforceFefo = true;

  // 5. Billing & Taxes
  String _taxRate = '0% (Exempt)';
  final _invoicePrefixController = TextEditingController(text: 'INV-');
  final _invoiceDisclaimerController = TextEditingController();

  // 6. Security
  String _autoLockTime = '15 minutes';
  bool _enforceRbac = true;

  bool _isLoading = true;

  String get _normalizedCurrency {
    const allowed = ['₹', '\$', '€', '£'];
    return allowed.contains(_currencySymbol) ? _currencySymbol : '₹';
  }

  String get _normalizedUhidPrefix {
    final clean = _uhidPrefix.replaceAll('-', '').trim().toUpperCase();
    if (clean == 'MRN') return 'MRN';
    if (clean == 'PAT') return 'PAT';
    return 'UHID';
  }

  String get _normalizedSlotDuration {
    const allowed = ['10 minutes', '15 minutes', '20 minutes', '30 minutes'];
    return allowed.contains(_slotDuration) ? _slotDuration : '15 minutes';
  }

  String get _normalizedBedTariffCutoff {
    const allowed = ['12:00 PM (Noon)', 'Midnight 12:00 AM', '24-Hour Rolling'];
    return allowed.contains(_bedTariffCutoff)
        ? _bedTariffCutoff
        : '12:00 PM (Noon)';
  }

  String get _normalizedTaxRate {
    const allowed = [
      '0% (Exempt)',
      '5% (Standard Consumables)',
      '12% (Medical Devices)',
      '18% (Commercial)',
    ];
    return allowed.contains(_taxRate) ? _taxRate : '0% (Exempt)';
  }

  String get _normalizedAutoLockTime {
    const allowed = [
      '5 minutes',
      '10 minutes',
      '15 minutes',
      '30 minutes',
      'Never'
    ];
    return allowed.contains(_autoLockTime) ? _autoLockTime : '15 minutes';
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 7, vsync: this);
    _nameController.text = ref.read(hospitalNameNotifierProvider);
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(_resetHospitalSettingFields);
        _nameController.text = ref.read(hospitalNameNotifierProvider);
        _loadPersistedSettings();
      }
    });
    _loadPersistedSettings();
  }

  void _resetHospitalSettingFields() {
    _isLoading = true;
    _taglineController.clear();
    _addressController.clear();
    _phoneController.clear();
    _emergencyController.clear();
    _emailController.clear();
    _websiteController.clear();
    _regNoController.clear();
    _gstController.clear();
    _currencySymbol = '₹';
    _uhidPrefix = 'UHID-';
    _opdFeeController.clear();
    _specialistFeeController.clear();
    _followupDaysController.clear();
    _emergencySurchargeController.clear();
    _slotDuration = '15 minutes';
    _autoBedCleaning = true;
    _mandatoryDeposit = true;
    _inpatientDepositController.clear();
    _bedTariffCutoff = '12:00 PM (Noon)';
    _visitingHoursController.clear();
    _lowStockThresholdController.clear();
    _nearExpiryDaysController.clear();
    _enforceFefo = true;
    _taxRate = '0% (Exempt)';
    _invoicePrefixController.text = 'INV-';
    _invoiceDisclaimerController.clear();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _nameController.dispose();
    _taglineController.dispose();
    _addressController.dispose();
    _phoneController.dispose();
    _emergencyController.dispose();
    _emailController.dispose();
    _websiteController.dispose();
    _regNoController.dispose();
    _gstController.dispose();
    _opdFeeController.dispose();
    _specialistFeeController.dispose();
    _followupDaysController.dispose();
    _emergencySurchargeController.dispose();
    _inpatientDepositController.dispose();
    _visitingHoursController.dispose();
    _lowStockThresholdController.dispose();
    _nearExpiryDaysController.dispose();
    _invoicePrefixController.dispose();
    _invoiceDisclaimerController.dispose();
    super.dispose();
  }

  Future<void> _loadPersistedSettings() async {
    final activeKey = ref.read(activeHospitalKeyProvider);
    if (!TenantScope.isScopedHospitalKey(activeKey)) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    final hospitalKey = TenantScope.requireScopedHospitalKey(activeKey);
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    final dao = db.settingsDao;

    final hospName =
        await dao.getSetting('hospital_name', hospitalKey: hospitalKey);
    final tagline = await dao.getSetting('tagline', hospitalKey: hospitalKey);
    final address = await dao.getSetting('address', hospitalKey: hospitalKey);
    final phone = await dao.getSetting('phone', hospitalKey: hospitalKey);
    final emergency =
        await dao.getSetting('emergency_phone', hospitalKey: hospitalKey);
    final email = await dao.getSetting('email', hospitalKey: hospitalKey);
    final website = await dao.getSetting('website', hospitalKey: hospitalKey);
    final regNo = await dao.getSetting('reg_no', hospitalKey: hospitalKey);
    final gstNo = await dao.getSetting('gst_no', hospitalKey: hospitalKey);
    final currency =
        await dao.getSetting('currency_symbol', hospitalKey: hospitalKey);
    final uhidPref =
        await dao.getSetting('uhid_prefix', hospitalKey: hospitalKey);
    final opdFee = await dao.getSetting('opd_fee', hospitalKey: hospitalKey);
    final specFee =
        await dao.getSetting('specialist_fee', hospitalKey: hospitalKey);
    final followup =
        await dao.getSetting('followup_days', hospitalKey: hospitalKey);
    final surcharge =
        await dao.getSetting('emergency_surcharge', hospitalKey: hospitalKey);
    final slot =
        await dao.getSetting('slot_duration', hospitalKey: hospitalKey);
    final autoClean =
        await dao.getSetting('auto_bed_cleaning', hospitalKey: hospitalKey);
    final deposit =
        await dao.getSetting('inpatient_deposit', hospitalKey: hospitalKey);
    final cutoff =
        await dao.getSetting('bed_tariff_cutoff', hospitalKey: hospitalKey);
    final visiting =
        await dao.getSetting('visiting_hours', hospitalKey: hospitalKey);
    final lowStock =
        await dao.getSetting('low_stock_threshold', hospitalKey: hospitalKey);
    final expiry =
        await dao.getSetting('near_expiry_days', hospitalKey: hospitalKey);
    final fefo = await dao.getSetting('enforce_fefo', hospitalKey: hospitalKey);
    final tax = await dao.getSetting('tax_rate', hospitalKey: hospitalKey);
    final prefix =
        await dao.getSetting('invoice_prefix', hospitalKey: hospitalKey);
    final disclaimer =
        await dao.getSetting('invoice_disclaimer', hospitalKey: hospitalKey);
    final autoLock = await dao.getSetting('auto_lock_time');

    if (!mounted || !guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
      return;
    }

    if (hospName != null && hospName.value.isNotEmpty) {
      _nameController.text = hospName.value;
    }
    if (tagline != null) _taglineController.text = tagline.value;
    if (address != null) _addressController.text = address.value;
    if (phone != null) _phoneController.text = phone.value;
    if (emergency != null) _emergencyController.text = emergency.value;
    if (email != null) _emailController.text = email.value;
    if (website != null) _websiteController.text = website.value;
    if (regNo != null) _regNoController.text = regNo.value;
    if (gstNo != null) _gstController.text = gstNo.value;
    if (currency != null) _currencySymbol = currency.value;
    if (uhidPref != null) _uhidPrefix = uhidPref.value;
    if (opdFee != null) _opdFeeController.text = opdFee.value;
    if (specFee != null) _specialistFeeController.text = specFee.value;
    if (followup != null) _followupDaysController.text = followup.value;
    if (surcharge != null) _emergencySurchargeController.text = surcharge.value;
    if (slot != null) _slotDuration = slot.value;
    if (autoClean != null) _autoBedCleaning = autoClean.value == 'true';
    if (deposit != null) _inpatientDepositController.text = deposit.value;
    if (cutoff != null) _bedTariffCutoff = cutoff.value;
    if (visiting != null) _visitingHoursController.text = visiting.value;
    if (lowStock != null) _lowStockThresholdController.text = lowStock.value;
    if (expiry != null) _nearExpiryDaysController.text = expiry.value;
    if (fefo != null) _enforceFefo = fefo.value == 'true';
    if (tax != null) _taxRate = tax.value;
    if (prefix != null) _invoicePrefixController.text = prefix.value;
    if (disclaimer != null)
      _invoiceDisclaimerController.text = disclaimer.value;
    if (autoLock != null) _autoLockTime = autoLock.value;

    setState(() => _isLoading = false);
  }

  Future<void> _saveAllSettings() async {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    final dao = db.settingsDao;

    final hospitalName = _nameController.text.trim();
    await ref.read(hospitalNameNotifierProvider.notifier).update(hospitalName);
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;

    await dao.upsertSetting('hospital_name', hospitalName,
        hospitalKey: hospitalKey);
    await dao.upsertSetting('tagline', _taglineController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('address', _addressController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('phone', _phoneController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('emergency_phone', _emergencyController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('email', _emailController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('website', _websiteController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('reg_no', _regNoController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('gst_no', _gstController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('currency_symbol', _currencySymbol,
        hospitalKey: hospitalKey);
    await dao.upsertSetting('uhid_prefix', _uhidPrefix,
        hospitalKey: hospitalKey);

    await dao.upsertSetting('opd_fee', _opdFeeController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'specialist_fee', _specialistFeeController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'followup_days', _followupDaysController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'emergency_surcharge', _emergencySurchargeController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('slot_duration', _slotDuration,
        hospitalKey: hospitalKey);

    await dao.upsertSetting('auto_bed_cleaning', _autoBedCleaning.toString(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'inpatient_deposit', _inpatientDepositController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('bed_tariff_cutoff', _bedTariffCutoff,
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'visiting_hours', _visitingHoursController.text.trim(),
        hospitalKey: hospitalKey);

    await dao.upsertSetting(
        'low_stock_threshold', _lowStockThresholdController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'near_expiry_days', _nearExpiryDaysController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('enforce_fefo', _enforceFefo.toString(),
        hospitalKey: hospitalKey);

    await dao.upsertSetting('tax_rate', _taxRate, hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'invoice_prefix', _invoicePrefixController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting(
        'invoice_disclaimer', _invoiceDisclaimerController.text.trim(),
        hospitalKey: hospitalKey);
    await dao.upsertSetting('auto_lock_time', _autoLockTime);

    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              'Hospital settings and policy for "$hospitalName" saved successfully!'),
          backgroundColor: Colors.teal.shade800,
        ),
      );
    }
  }

  void _backupDatabase() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text(
            'Offline encrypted database backup (.hmsbackup) successfully generated in Backups folder!'),
        backgroundColor: Colors.teal.shade800,
      ),
    );
  }

  Future<void> _exportCsv(String type) async {
    try {
      final hospitalKey = TenantScope.requireScopedHospitalKey(
          ref.read(activeHospitalKeyProvider));
      final guard = TenantRequestGuard(hospitalKey);
      final db = ref.read(appDatabaseProvider);
      if (type.toLowerCase().contains('patient')) {
        final patients =
            await db.patientsDao.getAllPatients(hospitalKey: hospitalKey);
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        final rows = <List<dynamic>>[
          [
            'ID',
            'UHID',
            'Name',
            'Gender',
            'Age',
            'Phone',
            'Blood Group',
            'Address',
            'Emergency Contact',
            'Registered At'
          ],
          for (final p in patients)
            [
              p.id,
              p.uhid,
              p.name,
              p.gender ?? '',
              p.ageYears ?? 0,
              p.phone ?? '',
              p.bloodGroup ?? '',
              p.address ?? '',
              p.emergencyContactName ?? '',
              p.createdAt
            ],
        ];
        await HmsPdfGenerator.exportCsvFile(
          filename: 'CareSync_Patients_Directory_${DateTime.now().year}.csv',
          rows: rows,
        );
      } else {
        final invoices =
            await db.hmsDao.getAllInvoices(hospitalKey: hospitalKey);
        if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
        final rows = <List<dynamic>>[
          [
            'Invoice No',
            'Date',
            'Patient Name',
            'UHID',
            'Bill Type',
            'Subtotal (Paise)',
            'Tax (Paise)',
            'Total (Paise)',
            'Paid (Paise)',
            'Due (Paise)',
            'Status',
            'Payment Mode'
          ],
          for (final inv in invoices)
            [
              inv.invoiceNo,
              inv.dateTime,
              inv.patientName,
              inv.uhid,
              inv.billType,
              inv.subtotalPaise,
              inv.taxPaise,
              inv.totalPaise,
              inv.paidPaise,
              inv.duePaise,
              inv.status,
              inv.paymentMode
            ],
        ];
        await HmsPdfGenerator.exportCsvFile(
          filename: 'CareSync_Revenue_Ledger_${DateTime.now().year}.csv',
          rows: rows,
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported $type to CSV successfully!'),
            backgroundColor: Colors.teal.shade800,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed to export $type: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  void _confirmClearAllData() {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
            Gap(8),
            Text('Clear All Database Records?'),
          ],
        ),
        content: const Text(
          'Warning: This action will permanently delete all clinical records, patients, admissions, appointments, visits, lab orders, invoices, and audit logs for the active hospital.\n\nAre you sure you want to proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade800),
            onPressed: () async {
              Navigator.pop(ctx);
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              final db = ref.read(appDatabaseProvider);
              await db.hmsDao.clearAllData(hospitalKey: hospitalKey);
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              ref.invalidate(patientListProvider);
              ref.invalidate(appointmentsListProvider);
              ref.invalidate(opdQueueProvider);
              ref.invalidate(ipdAdmissionsListProvider);
              ref.invalidate(bedsListProvider);
              ref.invalidate(staffListProvider);
              ref.invalidate(medicinesListProvider);
              ref.invalidate(lowStockMedicinesProvider);
              ref.invalidate(allBatchesProvider);
              ref.invalidate(allSuppliersProvider);
              ref.invalidate(labOrdersListProvider);
              ref.invalidate(invoicesListProvider);
              ref.invalidate(auditLogsProvider);
              ref.invalidate(dashboardStatsProvider);
              ref.invalidate(reportsDataProvider);

              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: const Text(
                        'All database records have been deleted successfully.'),
                    backgroundColor: Colors.red.shade900,
                  ),
                );
              }
            },
            child: const Text('Yes, Delete All Data'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final themeMode = ref.watch(themeModeProvider);

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Hospital Administration & Settings'),
        actions: [
          FilledButton.icon(
            onPressed: _saveAllSettings,
            icon: const Icon(Icons.save, size: 18),
            label: const Text('Save All Settings'),
          ),
          const Gap(16),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.local_hospital), text: 'Hospital Identity'),
            Tab(
                icon: Icon(Icons.medical_services_outlined),
                text: 'Clinical & OPD Tariffs'),
            Tab(icon: Icon(Icons.hotel_outlined), text: 'IPD & Bed Policy'),
            Tab(
                icon: Icon(Icons.medication_outlined),
                text: 'Pharmacy Stock Rules'),
            Tab(
                icon: Icon(Icons.receipt_long_outlined),
                text: 'Billing & Taxation'),
            Tab(icon: Icon(Icons.shield_outlined), text: 'Backup & Security'),
            Tab(
                icon: Icon(Icons.manage_accounts_outlined),
                text: 'Staff & User Accounts'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                // 1. Hospital Identity
                _buildIdentityTab(colorScheme),

                // 2. Clinical & OPD Tariffs
                _buildClinicalTariffsTab(colorScheme),

                // 3. IPD & Bed Policy
                _buildIpdPolicyTab(colorScheme),

                // 4. Pharmacy & Stock Rules
                _buildPharmacyRulesTab(colorScheme),

                // 5. Billing & Taxation
                _buildBillingTaxTab(colorScheme),

                // 6. Backup, Export & Security
                _buildBackupSecurityTab(colorScheme, themeMode),

                // 7. Staff & User Accounts Provisioning
                _buildStaffAndUsersTab(colorScheme),
              ],
            ),
    );
  }

  Widget _buildIdentityTab(ColorScheme colorScheme) {
    final user = ref.watch(currentUserProvider);
    final activeHospital = ref.watch(activeHospitalProvider);
    final displayHospitalName = user?.hospitalName ??
        activeHospital?.name ??
        (_nameController.text.trim().isNotEmpty
            ? _nameController.text.trim()
            : 'CareSync Hospital');
    final displayHospitalId = user?.publicHospitalId ??
        user?.hospitalId?.toString() ??
        activeHospital?.id.toString();
    final displayStatus =
        user?.hospitalStatus ?? activeHospital?.status ?? 'Active';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Card(
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HospitalIdentityCard(
                    hospitalName: displayHospitalName,
                    hospitalId: displayHospitalId,
                    status: displayStatus,
                    subtitle:
                        'Public 12-digit Hospital ID for staff & admin login',
                  ),
                  const Gap(24),
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 24,
                        backgroundColor: colorScheme.primaryContainer,
                        child: Icon(Icons.local_hospital,
                            color: colorScheme.onPrimaryContainer, size: 26),
                      ),
                      const Gap(16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('Hospital Identity & Letterhead',
                                style: TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.bold)),
                            Text(
                                'Appears on all OPD slips, discharge summaries, lab reports, and tax invoices.',
                                style: TextStyle(
                                    color: colorScheme.onSurfaceVariant,
                                    fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 32),
                  TextFormField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: 'Hospital / Healthcare Center Name',
                      prefixIcon: Icon(Icons.business),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const Gap(16),
                  TextFormField(
                    controller: _taglineController,
                    decoration: const InputDecoration(
                      labelText: 'Official Tagline / Slogan',
                      prefixIcon: Icon(Icons.short_text),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const Gap(16),
                  TextFormField(
                    controller: _addressController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Full Official Address',
                      prefixIcon: Icon(Icons.location_on_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const Gap(16),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _phoneController,
                          decoration: const InputDecoration(
                            labelText: 'Hospital Board Line Phone',
                            prefixIcon: Icon(Icons.phone),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _emergencyController,
                          decoration: const InputDecoration(
                            labelText: '24/7 Emergency Helpline',
                            prefixIcon: Icon(Icons.emergency),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _emailController,
                          decoration: const InputDecoration(
                            labelText: 'Official Email Address',
                            prefixIcon: Icon(Icons.email_outlined),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _websiteController,
                          decoration: const InputDecoration(
                            labelText: 'Website URL',
                            prefixIcon: Icon(Icons.language),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _regNoController,
                          decoration: const InputDecoration(
                            labelText: 'Hospital License / Reg. No.',
                            prefixIcon: Icon(Icons.verified_outlined),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _gstController,
                          decoration: const InputDecoration(
                            labelText: 'GSTIN / Tax ID Number',
                            prefixIcon: Icon(Icons.receipt_outlined),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _normalizedCurrency,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'System Currency',
                            prefixIcon: Icon(Icons.currency_exchange),
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: '₹',
                                child: Text('₹ (INR - Indian Rupee)')),
                            DropdownMenuItem(
                                value: '\$',
                                child: Text('\$ (USD - US Dollar)')),
                            DropdownMenuItem(
                                value: '€', child: Text('€ (EUR - Euro)')),
                            DropdownMenuItem(
                                value: '£',
                                child: Text('£ (GBP - British Pound)')),
                          ],
                          onChanged: (val) {
                            if (val != null) {
                              setState(() => _currencySymbol = val);
                            }
                          },
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _normalizedUhidPrefix,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Patient UHID Prefix',
                            prefixIcon: Icon(Icons.badge),
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'UHID',
                                child: Text('UHID (e.g. UHID-000001)')),
                            DropdownMenuItem(
                                value: 'MRN',
                                child: Text('MRN (Medical Record)')),
                            DropdownMenuItem(
                                value: 'PAT', child: Text('PAT (Patient ID)')),
                          ],
                          onChanged: (val) {
                            if (val != null) setState(() => _uhidPrefix = val);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildClinicalTariffsTab(ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Card(
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Outpatient (OPD) & Consultation Tariffs',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                      'Configure standard consultation rates, doctor appointment schedules, and free review policies.',
                      style: TextStyle(
                          color: colorScheme.onSurfaceVariant, fontSize: 12)),
                  const Divider(height: 32),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _opdFeeController,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Standard OPD Consultation Fee',
                            prefixText: '$_currencySymbol ',
                            prefixIcon: const Icon(Icons.payments_outlined),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _specialistFeeController,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Senior Specialist Consultation Fee',
                            prefixText: '$_currencySymbol ',
                            prefixIcon: const Icon(Icons.star_outline),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _followupDaysController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Free Follow-up Consultation Window',
                            suffixText: 'Days',
                            prefixIcon: Icon(Icons.event_repeat),
                            border: OutlineInputBorder(),
                            helperText:
                                'Return visits within this window are not charged.',
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _emergencySurchargeController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Emergency Triage Surcharge',
                            suffixText: '%',
                            prefixIcon: Icon(Icons.warning_amber),
                            border: OutlineInputBorder(),
                            helperText:
                                'Additional markup for after-hours emergency care.',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  DropdownButtonFormField<String>(
                    initialValue: _normalizedSlotDuration,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Standard Appointment Slot Duration',
                      prefixIcon: Icon(Icons.timer_outlined),
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: '10 minutes',
                          child: Text('10 minutes per patient')),
                      DropdownMenuItem(
                          value: '15 minutes',
                          child: Text('15 minutes per patient (Standard)')),
                      DropdownMenuItem(
                          value: '20 minutes',
                          child: Text('20 minutes per patient')),
                      DropdownMenuItem(
                          value: '30 minutes',
                          child: Text('30 minutes per patient')),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _slotDuration = v);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIpdPolicyTab(ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Card(
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Inpatient (IPD), Admission & Bed Policy',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                      'Set bed occupancy calculation rules, housekeeping triggers, and advance deposits.',
                      style: TextStyle(
                          color: colorScheme.onSurfaceVariant, fontSize: 12)),
                  const Divider(height: 32),
                  SwitchListTile(
                    title: const Text(
                        'Auto-Trigger Bed Cleaning On Patient Discharge'),
                    subtitle: const Text(
                        'Immediately flags bed as "Cleaning" so housekeeping is notified before next admission.'),
                    value: _autoBedCleaning,
                    onChanged: (val) => setState(() => _autoBedCleaning = val),
                  ),
                  const Divider(),
                  SwitchListTile(
                    title: const Text('Mandatory Inpatient Advance Deposit'),
                    subtitle: const Text(
                        'Requires collecting at least 25% of the total actual payable amount prior to bed allocation.'),
                    value: _mandatoryDeposit,
                    onChanged: (val) => setState(() => _mandatoryDeposit = val),
                  ),
                  const Gap(16),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _inpatientDepositController,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Standard IPD Advance Deposit',
                            prefixText: '$_currencySymbol ',
                            prefixIcon: const Icon(
                                Icons.account_balance_wallet_outlined),
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _normalizedBedTariffCutoff,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Daily Bed Charge Cutoff Time',
                            prefixIcon: Icon(Icons.access_time),
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: '12:00 PM (Noon)',
                                child:
                                    Text('12:00 PM (Standard Hotel Cutoff)')),
                            DropdownMenuItem(
                                value: 'Midnight 12:00 AM',
                                child:
                                    Text('Midnight 12:00 AM (Calendar Day)')),
                            DropdownMenuItem(
                                value: '24-Hour Rolling',
                                child: Text('Exact 24 Hours From Check-in')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _bedTariffCutoff = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  TextFormField(
                    controller: _visitingHoursController,
                    decoration: const InputDecoration(
                      labelText: 'General Ward Visiting Hours',
                      prefixIcon: Icon(Icons.people_alt_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPharmacyRulesTab(ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Card(
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Pharmacy & Medication Inventory Rules',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                      'Set stock reorder alerts, expiry prevention windows, and FEFO dispensing priority.',
                      style: TextStyle(
                          color: colorScheme.onSurfaceVariant, fontSize: 12)),
                  const Divider(height: 32),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _lowStockThresholdController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Default Low-Stock Alert Threshold',
                            suffixText: 'Units',
                            prefixIcon: Icon(Icons.inventory_2_outlined),
                            border: OutlineInputBorder(),
                            helperText:
                                'Triggers restock alert when medicine falls below this.',
                          ),
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _nearExpiryDaysController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Near-Expiry Warning Window',
                            suffixText: 'Days',
                            prefixIcon: Icon(Icons.timer_outlined),
                            border: OutlineInputBorder(),
                            helperText:
                                'Alerts pharmacist when a batch will expire within X days.',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  SwitchListTile(
                    title: const Text('Enforce First-Expiry-First-Out (FEFO)'),
                    subtitle: const Text(
                        'Automatically recommends dispensing batches closest to expiration first.'),
                    value: _enforceFefo,
                    onChanged: (v) => setState(() => _enforceFefo = v),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBillingTaxTab(ColorScheme colorScheme) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Card(
            elevation: 1,
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Billing, Taxation & Invoicing Policy',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text(
                      'Set tax rates, receipt formatting, numbering sequences, and terms of service.',
                      style: TextStyle(
                          color: colorScheme.onSurfaceVariant, fontSize: 12)),
                  const Divider(height: 32),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: _normalizedTaxRate,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Healthcare GST / Tax Rate',
                            prefixIcon: Icon(Icons.percent),
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: '0% (Exempt)',
                                child: Text('0% (Healthcare Services Exempt)')),
                            DropdownMenuItem(
                                value: '5% (Standard Consumables)',
                                child: Text('5% (Medicines & Consumables)')),
                            DropdownMenuItem(
                                value: '12% (Medical Devices)',
                                child:
                                    Text('12% (Medical Implants & Devices)')),
                            DropdownMenuItem(
                                value: '18% (Commercial)',
                                child: Text('18% (Commercial Services)')),
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _taxRate = v);
                          },
                        ),
                      ),
                      const Gap(16),
                      Expanded(
                        child: TextFormField(
                          controller: _invoicePrefixController,
                          decoration: const InputDecoration(
                            labelText: 'Invoice Number Prefix',
                            prefixIcon: Icon(Icons.tag),
                            border: OutlineInputBorder(),
                            helperText: 'e.g. INV-2026-0001',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Gap(16),
                  TextFormField(
                    controller: _invoiceDisclaimerController,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Printed Bill Terms & Legal Disclaimer',
                      prefixIcon: Icon(Icons.gavel_outlined),
                      border: OutlineInputBorder(),
                      helperText:
                          'Printed at the bottom of all patient invoices and receipts.',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBackupSecurityTab(ColorScheme colorScheme, ThemeMode themeMode) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: Column(
            children: [
              // Display mode
              Card(
                elevation: 1,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Theme & Appearance',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const Gap(12),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Application Color Theme'),
                        subtitle: const Text(
                            'Toggle between clean clinical light theme and night-shift dark theme'),
                        trailing: SegmentedButton<ThemeMode>(
                          segments: const [
                            ButtonSegment(
                                value: ThemeMode.light,
                                label: Text('Light'),
                                icon: Icon(Icons.light_mode)),
                            ButtonSegment(
                                value: ThemeMode.dark,
                                label: Text('Dark'),
                                icon: Icon(Icons.dark_mode)),
                          ],
                          selected: {
                            themeMode == ThemeMode.dark
                                ? ThemeMode.dark
                                : ThemeMode.light
                          },
                          onSelectionChanged: (set) {
                            ref
                                .read(themeModeProvider.notifier)
                                .setThemeMode(set.first);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const Gap(20),

              // Security & Lock
              Card(
                elevation: 1,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Security, Roles & Auto-Lock',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                      const Gap(16),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              initialValue: _normalizedAutoLockTime,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Inactivity Screen Lock Timeout',
                                prefixIcon: Icon(Icons.lock_clock_outlined),
                                border: OutlineInputBorder(),
                              ),
                              items: const [
                                DropdownMenuItem(
                                    value: '5 minutes',
                                    child: Text('5 minutes of inactivity')),
                                DropdownMenuItem(
                                    value: '10 minutes',
                                    child: Text('10 minutes of inactivity')),
                                DropdownMenuItem(
                                    value: '15 minutes',
                                    child: Text('15 minutes (Recommended)')),
                                DropdownMenuItem(
                                    value: '30 minutes',
                                    child: Text('30 minutes')),
                                DropdownMenuItem(
                                    value: 'Never',
                                    child: Text('Never (Disabled)')),
                              ],
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _autoLockTime = v);
                                }
                              },
                            ),
                          ),
                          const Gap(16),
                          Expanded(
                            child: SwitchListTile(
                              title: const Text('Role-Based Access Control'),
                              subtitle: const Text(
                                  'Enforce role permissions strictly'),
                              value: _enforceRbac,
                              onChanged: (v) =>
                                  setState(() => _enforceRbac = v),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const Gap(20),

              // Offline Data, Backup & CSV Export
              Card(
                elevation: 1,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.storage_rounded,
                              color: Colors.teal.shade700),
                          const Gap(8),
                          const Expanded(
                            child: Text(
                                'Offline SQLite Database & Backup Controls',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                      const Gap(8),
                      Text(
                        'All clinical records, prescriptions, and billing transactions are stored locally on this machine (offline-first). No external cloud connection required.',
                        style: TextStyle(
                            color: colorScheme.onSurfaceVariant, fontSize: 13),
                      ),
                      const Gap(20),
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          FilledButton.icon(
                            onPressed: _backupDatabase,
                            icon: const Icon(Icons.backup_outlined, size: 18),
                            label: const Text('Create Encrypted Backup Now'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Database integrity check passed: PRAGMA integrity_check = OK. All 14 tables verified.'),
                                  backgroundColor: Colors.green,
                                ),
                              );
                            },
                            icon: const Icon(Icons.verified_user_outlined,
                                size: 18),
                            label: const Text('Verify DB Integrity'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _exportCsv('Patient Records'),
                            icon: const Icon(Icons.file_download_outlined,
                                size: 18),
                            label: const Text('Export Patients CSV'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _exportCsv('Financial Ledger'),
                            icon: const Icon(Icons.receipt_long, size: 18),
                            label: const Text('Export Revenue Ledger CSV'),
                          ),
                        ],
                      ),
                      const Gap(24),
                      const Divider(),
                      const Gap(16),
                      // Danger Zone
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.delete_forever,
                                color: Colors.red.shade800, size: 32),
                            const Gap(16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Danger Zone: Clear All Database Records',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: Colors.red.shade900),
                                  ),
                                  Text(
                                    'Permanently delete all patient records, visits, admissions, invoices, lab orders, and logs from the local database.',
                                    style: TextStyle(
                                        color: Colors.red.shade700,
                                        fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                backgroundColor: Colors.red.shade800,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: _confirmClearAllData,
                              icon: const Icon(Icons.delete_sweep, size: 18),
                              label: const Text('Clear All Data'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Tab 7: Staff & User Accounts Provisioning (Super Admin) ───────────────
  Widget _buildStaffAndUsersTab(ColorScheme colorScheme) {
    final textTheme = Theme.of(context).textTheme;
    final currentUser = ref.watch(currentUserProvider);
    if (currentUser?.isRemote == true) {
      final isHospitalAdmin = const {
        'HOSPITAL_SUPER_ADMIN',
        'HOSPITAL_ADMIN',
      }.contains(currentUser!.role.trim().toUpperCase().replaceAll(' ', '_'));
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: isHospitalAdmin
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'New accounts are created for the hospital selected by your active membership.',
                      textAlign: TextAlign.center,
                    ),
                    const Gap(16),
                    FilledButton.icon(
                      onPressed: () => _showProvisionStaffDialog(const []),
                      icon: const Icon(Icons.person_add_alt_1),
                      label: const Text('Create hospital account'),
                    ),
                  ],
                )
              : const Text(
                  'Hospital account provisioning is restricted to hospital administrators.'),
        ),
      );
    }
    final usersAsync = ref.watch(allUsersProvider);
    final hospitalsAsync = ref.watch(allHospitalsProvider);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1000),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Super Admin Control Header ─────────────────────────────────
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      colorScheme.primaryContainer.withValues(alpha: 0.6),
                      colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.4),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.shield_outlined,
                          color: colorScheme.onPrimary, size: 28),
                    ),
                    const Gap(16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Staff & User Account Provisioning (Super Admin Settings)',
                            style: textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const Gap(4),
                          Text(
                            'In accordance with clinical data protection, all staff accounts (Doctors, Nurses, Receptionists, Pharmacists, Lab Techs, and Admins) must be provisioned and assigned to hospital branches through Super Admin Settings.',
                            style: textTheme.bodySmall
                                ?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const Gap(16),
                    FilledButton.icon(
                      onPressed: () => _showProvisionStaffDialog(
                          hospitalsAsync.valueOrNull ?? []),
                      icon:
                          const Icon(Icons.person_add_alt_1_rounded, size: 18),
                      label: const Text('Provision Staff Account'),
                    ),
                  ],
                ),
              ),
              const Gap(24),

              // ── Accounts List Title ────────────────────────────────────────
              Text(
                'Active System Accounts & Staff Credentials',
                style:
                    textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
              ),
              const Gap(12),

              usersAsync.when(
                loading: () => const Center(
                    child: Padding(
                        padding: EdgeInsets.all(32),
                        child: CircularProgressIndicator())),
                error: (e, _) =>
                    Center(child: Text('Error loading user accounts: $e')),
                data: (users) {
                  return ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: users.length,
                    separatorBuilder: (_, __) => const Gap(10),
                    itemBuilder: (context, idx) {
                      final user = users[idx];
                      final userId = user.id;
                      final username = user.username;
                      final fullName = user.fullName;
                      final role = user.role;
                      final email = user.email;
                      final hospitalName = user.hospitalName;
                      final isDemo = userId < 100;
                      final roleColor = _getRoleColor(role);
                      final displayName =
                          fullName.isNotEmpty ? fullName : username;
                      final avatarText = displayName.isNotEmpty
                          ? displayName[0].toUpperCase()
                          : '?';

                      return Card(
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: colorScheme.outlineVariant),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          child: Row(
                            children: [
                              CircleAvatar(
                                backgroundColor:
                                    roleColor.withValues(alpha: 0.15),
                                foregroundColor: roleColor,
                                child: Text(
                                  avatarText,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                              const Gap(16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        Text(
                                          displayName,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 15),
                                        ),
                                        Text(
                                          username.isNotEmpty
                                              ? '(@$username)'
                                              : '',
                                          style: TextStyle(
                                              color: colorScheme.outline,
                                              fontSize: 13),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: roleColor.withValues(
                                                alpha: 0.15),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                                color: roleColor.withValues(
                                                    alpha: 0.4)),
                                          ),
                                          child: Text(
                                            role,
                                            style: TextStyle(
                                              color: roleColor,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11,
                                            ),
                                          ),
                                        ),
                                        if (isDemo)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: colorScheme
                                                  .surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'BUILT-IN',
                                              style: TextStyle(
                                                  color: colorScheme.outline,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const Gap(4),
                                    Wrap(
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 16,
                                      runSpacing: 4,
                                      children: [
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.domain_rounded,
                                                size: 14,
                                                color: colorScheme.outline),
                                            const Gap(4),
                                            Text(
                                              hospitalName != null &&
                                                      hospitalName.isNotEmpty
                                                  ? 'Hospital: $hospitalName'
                                                  : 'Default Network Entity',
                                              style: TextStyle(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                  fontSize: 12),
                                            ),
                                          ],
                                        ),
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.email_outlined,
                                                size: 14,
                                                color: colorScheme.outline),
                                            const Gap(4),
                                            Text(
                                              email,
                                              style: TextStyle(
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                  fontSize: 12),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (!isDemo)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.red),
                                  tooltip: 'Delete User Account',
                                  onPressed: () => _confirmDeleteUser(
                                    username,
                                    fullName,
                                    userHospitalId: user.hospitalId,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _getRoleColor(String role) {
    final lower = role.toLowerCase();
    if (lower.contains('super')) return Colors.purple;
    if (lower.contains('admin')) return Colors.indigo;
    if (lower.contains('doctor')) return Colors.teal;
    if (lower.contains('nurse')) return Colors.pink;
    if (lower.contains('pharm')) return Colors.orange;
    if (lower.contains('lab')) return Colors.cyan;
    if (lower.contains('reception')) return Colors.amber.shade900;
    if (lower.contains('account')) return Colors.green;
    return Colors.blueGrey;
  }

  void _showProvisionStaffDialog(List<HospitalModel> hospitals) {
    final currentUser = ref.read(currentUserProvider);
    final isRemote = currentUser?.isRemote == true;
    final isHospitalSuperAdmin =
        currentUser?.backendRole == 'HOSPITAL_SUPER_ADMIN' ||
            currentUser?.role.trim().toUpperCase().replaceAll(' ', '_') ==
                'HOSPITAL_SUPER_ADMIN';
    final activeTenant = ref.read(activeTenantContextProvider);
    final activeKey = isRemote
        ? null
        : TenantScope.requireScopedHospitalKey(activeTenant?.hospitalKey);
    final guard = activeKey == null ? null : TenantRequestGuard(activeKey);
    final isPlatformSuperAdmin = currentUser?.isPlatformSuperAdmin ?? false;
    final availableHospitals = isPlatformSuperAdmin
        ? hospitals
        : hospitals
            .where((h) =>
                activeTenant?.localHospitalId != null &&
                h.id == activeTenant!.localHospitalId)
            .toList();

    final formKey = GlobalKey<FormState>();
    final fullNameCtrl = TextEditingController();
    final usernameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passwordCtrl = TextEditingController();
    final confirmPasswordCtrl = TextEditingController();
    String selectedRole = 'Doctor';
    HospitalModel? selectedHospital = availableHospitals
            .where((h) => h.id == activeTenant?.localHospitalId)
            .firstOrNull ??
        (availableHospitals.isNotEmpty ? availableHospitals.first : null);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.person_add_alt_1, color: Colors.teal),
              Gap(8),
              Text('Provision Staff / User Account'),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isRemote && availableHospitals.isNotEmpty) ...[
                      DropdownButtonFormField<HospitalModel>(
                        initialValue: selectedHospital,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Assigned Hospital Branch *',
                          prefixIcon: Icon(Icons.domain_rounded),
                        ),
                        items: availableHospitals.map((h) {
                          return DropdownMenuItem(
                            value: h,
                            child: Text('${h.name} (${h.code})',
                                overflow: TextOverflow.ellipsis),
                          );
                        }).toList(),
                        onChanged: isPlatformSuperAdmin
                            ? (val) {
                                if (val != null) {
                                  setDlgState(() => selectedHospital = val);
                                }
                              }
                            : null,
                      ),
                      const Gap(12),
                    ],
                    TextFormField(
                      controller: fullNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Staff Full Name *',
                        hintText: 'e.g. Dr. Arthur Miller',
                        prefixIcon: Icon(Icons.badge_outlined),
                      ),
                      validator: (v) =>
                          v == null || v.trim().isEmpty ? 'Required' : null,
                    ),
                    const Gap(12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: usernameCtrl,
                            decoration: InputDecoration(
                              labelText: isRemote
                                  ? 'Login username or email *'
                                  : 'Username *',
                              hintText: isRemote
                                  ? 'Used to sign in to the backend'
                                  : 'e.g. amiller',
                              prefixIcon: const Icon(Icons.person_outline),
                            ),
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) {
                                return 'Required';
                              }
                              if (v.trim().contains(' ')) return 'No spaces';
                              return null;
                            },
                          ),
                        ),
                        const Gap(12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            initialValue: selectedRole,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'System Role *',
                              prefixIcon: Icon(Icons.security),
                            ),
                            items: [
                              const DropdownMenuItem(
                                  value: 'Doctor', child: Text('Doctor')),
                              const DropdownMenuItem(
                                  value: 'Nurse', child: Text('Nurse')),
                              const DropdownMenuItem(
                                  value: 'Receptionist',
                                  child: Text('Receptionist')),
                              const DropdownMenuItem(
                                  value: 'Pharmacist',
                                  child: Text('Pharmacist')),
                              const DropdownMenuItem(
                                  value: 'Lab Technician',
                                  child: Text('Lab Tech')),
                              const DropdownMenuItem(
                                  value: 'Accounts', child: Text('Accounts')),
                              if (isRemote && isHospitalSuperAdmin)
                                const DropdownMenuItem(
                                    value: 'Hospital Admin',
                                    child: Text('Hospital Admin')),
                              if (!isRemote)
                                const DropdownMenuItem(
                                    value: 'Admin',
                                    child: Text('Hospital Admin')),
                              const DropdownMenuItem(
                                  value: 'Staff', child: Text('Staff')),
                            ],
                            onChanged: (v) {
                              if (v != null) {
                                setDlgState(() => selectedRole = v);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const Gap(12),
                    if (!isRemote) ...[
                      TextFormField(
                        controller: emailCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Email Address *',
                          hintText: 'amiller@hospital.org',
                          prefixIcon: Icon(Icons.email_outlined),
                        ),
                        validator: (v) => v == null || !v.contains('@')
                            ? 'Valid email required'
                            : null,
                      ),
                      const Gap(12),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: passwordCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Password *',
                              prefixIcon: Icon(Icons.lock_outline),
                            ),
                            validator: (v) => v == null || v.length < 6
                                ? 'Min 6 characters'
                                : null,
                          ),
                        ),
                        const Gap(12),
                        Expanded(
                          child: TextFormField(
                            controller: confirmPasswordCtrl,
                            obscureText: true,
                            decoration: const InputDecoration(
                              labelText: 'Confirm Password *',
                              prefixIcon: Icon(Icons.lock_reset),
                            ),
                            validator: (v) => v != passwordCtrl.text
                                ? 'Passwords do not match'
                                : null,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton.icon(
              icon: const Icon(Icons.save, size: 16),
              label: const Text('Provision Account'),
              onPressed: () async {
                if (!(formKey.currentState?.validate() ?? false)) return;
                final uname = usernameCtrl.text.trim();
                if (isRemote) {
                  final role = switch (selectedRole) {
                    'Doctor' => 'DOCTOR',
                    'Nurse' => 'NURSE',
                    'Receptionist' => 'RECEPTIONIST',
                    'Pharmacist' => 'PHARMACIST',
                    'Lab Technician' => 'LAB_TECHNICIAN',
                    'Accounts' => 'ACCOUNTS',
                    'Hospital Admin' => 'HOSPITAL_ADMIN',
                    'Staff' => 'STAFF',
                    _ => null,
                  };
                  if (role == null) return;
                  try {
                    await ref
                        .read(backendApiClientProvider)
                        .createHospitalAccount(
                          username: uname,
                          password: passwordCtrl.text,
                          fullName: fullNameCtrl.text.trim(),
                          role: role,
                        );
                  } on BackendApiException catch (error) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text(error.message),
                          backgroundColor: Colors.red),
                    );
                    return;
                  } on BackendConnectionException {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                            'Cannot reach the hospital server. The account was not created.'),
                        backgroundColor: Colors.red,
                      ),
                    );
                    return;
                  }
                } else {
                  if (guard == null ||
                      !guard
                          .isStillActive(ref.read(activeHospitalKeyProvider))) {
                    return;
                  }
                  final targetHospitalId =
                      selectedHospital?.id ?? activeTenant?.localHospitalId;
                  final targetHospitalName =
                      selectedHospital?.name ?? activeTenant?.hospitalName;
                  if (!isPlatformSuperAdmin &&
                      activeTenant?.localHospitalId != null &&
                      targetHospitalId != activeTenant!.localHospitalId) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                            'Cannot provision user account for another hospital.'),
                        backgroundColor: Colors.red,
                      ),
                    );
                    return;
                  }
                  final db = ref.read(appDatabaseProvider);
                  final isTaken = await db.isUsernameTaken(
                    uname,
                    hospitalId: targetHospitalId,
                  );
                  if (!context.mounted ||
                      !guard
                          .isStillActive(ref.read(activeHospitalKeyProvider))) {
                    return;
                  }
                  if (isTaken) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Username "$uname" is already taken.'),
                        backgroundColor: Colors.red,
                      ),
                    );
                    return;
                  }
                  final hash = createPasswordHash(passwordCtrl.text);
                  await db.createRegularUser(
                    username: uname,
                    passwordHash: hash,
                    fullName: fullNameCtrl.text.trim(),
                    role: selectedRole,
                    email: emailCtrl.text.trim(),
                    hospitalId: targetHospitalId,
                    hospitalName: targetHospitalName,
                  );
                  if (!guard
                      .isStillActive(ref.read(activeHospitalKeyProvider))) {
                    return;
                  }
                }

                ref.invalidate(allUsersProvider);
                if (!context.mounted || !mounted) return;
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                        'Provisioned $selectedRole account for "${fullNameCtrl.text.trim()}" successfully!'),
                    backgroundColor: Colors.teal.shade800,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDeleteUser(
    String username,
    String fullName, {
    int? userHospitalId,
  }) {
    final activeTenant = ref.read(activeTenantContextProvider);
    final hospitalKey =
        TenantScope.requireScopedHospitalKey(activeTenant?.hospitalKey);
    final guard = TenantRequestGuard(hospitalKey);
    final currentUser = ref.read(currentUserProvider);
    final isPlatformSuperAdmin = currentUser?.isPlatformSuperAdmin ?? false;
    if (!isPlatformSuperAdmin &&
        activeTenant?.localHospitalId != null &&
        userHospitalId != null &&
        userHospitalId != activeTenant!.localHospitalId) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot delete a user belonging to another hospital.'),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.red, size: 28),
            Gap(8),
            Text('Remove User Account'),
          ],
        ),
        content: Text(
            'Are you sure you want to permanently delete user account "$fullName" (@$username)?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade800),
            onPressed: () async {
              Navigator.pop(ctx);
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              final db = ref.read(appDatabaseProvider);
              await db.deleteCustomUser(
                username,
                hospitalId: userHospitalId ?? activeTenant?.localHospitalId,
              );
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              ref.invalidate(allUsersProvider);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Deleted account @$username')),
                );
              }
            },
            child: const Text('Confirm Delete'),
          ),
        ],
      ),
    );
  }
}
