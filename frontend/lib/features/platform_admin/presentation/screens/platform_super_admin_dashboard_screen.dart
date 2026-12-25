import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/router/app_routes.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';

enum _PlatformNavSection {
  dashboard('Dashboard', Icons.dashboard_outlined),
  hospitals('Hospital Management', Icons.local_hospital_outlined),
  registrations('Registration Requests', Icons.fact_check_outlined),
  statuses('Hospital Status', Icons.rule_folder_outlined),
  subscriptions('Subscriptions', Icons.workspace_premium_outlined),
  configuration('Platform Config', Icons.tune_outlined),
  admins('Platform Admins', Icons.admin_panel_settings_outlined),
  auditLogs('Audit Logs', Icons.history_rounded),
  monitoring('System Monitoring', Icons.monitor_heart_outlined),
  developerAccess('Developer Access', Icons.key_outlined);

  const _PlatformNavSection(this.label, this.icon);
  final String label;
  final IconData icon;
}

class PlatformSuperAdminDashboardScreen extends ConsumerStatefulWidget {
  const PlatformSuperAdminDashboardScreen({super.key});

  @override
  ConsumerState<PlatformSuperAdminDashboardScreen> createState() =>
      _PlatformSuperAdminDashboardScreenState();
}

class _PlatformSuperAdminDashboardScreenState
    extends ConsumerState<PlatformSuperAdminDashboardScreen> {
  static const _brandBlue = Color(0xFF0E3B6C);

  _PlatformNavSection _section = _PlatformNavSection.dashboard;
  bool _loading = false;
  String? _error;

  Map<String, dynamic>? _dashboard;
  List<Map<String, dynamic>> _hospitals = const [];
  List<Map<String, dynamic>> _pendingRegs = const [];
  Map<String, dynamic>? _settings;
  List<Map<String, dynamic>> _admins = const [];
  List<Map<String, dynamic>> _auditLogs = const [];
  int _auditTotal = 0;
  int _auditPage = 0;
  Map<String, dynamic>? _monitoring;
  Map<String, dynamic>? _devStatus;

  final _hospitalSearchCtrl = TextEditingController();
  String _hospitalStatusFilter = '';
  final _auditSearchCtrl = TextEditingController();
  String _auditResultFilter = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadSection());
  }

  @override
  void dispose() {
    _hospitalSearchCtrl.dispose();
    _auditSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadSection() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final api = ref.read(backendApiClientProvider);
    try {
      switch (_section) {
        case _PlatformNavSection.dashboard:
          final data = await api.platformDashboard();
          if (mounted) setState(() => _dashboard = data);
        case _PlatformNavSection.hospitals:
        case _PlatformNavSection.statuses:
          final data = await api.searchPlatformHospitals(
            query: _hospitalSearchCtrl.text,
            status: _hospitalStatusFilter,
            size: 50,
          );
          final items = (data['items'] as List?)
                  ?.whereType<Map<String, dynamic>>()
                  .toList() ??
              const [];
          if (mounted) setState(() => _hospitals = items);
        case _PlatformNavSection.registrations:
          final items = await api.pendingHospitalRegistrations();
          if (mounted) setState(() => _pendingRegs = items);
        case _PlatformNavSection.subscriptions:
          break;
        case _PlatformNavSection.configuration:
          final data = await api.platformSettings();
          if (mounted) setState(() => _settings = data);
        case _PlatformNavSection.admins:
          final items = await api.platformAdmins();
          if (mounted) setState(() => _admins = items);
        case _PlatformNavSection.auditLogs:
          final data = await api.platformAuditLogs(
            query: _auditSearchCtrl.text,
            result: _auditResultFilter,
            page: _auditPage,
            size: 20,
          );
          final items = (data['items'] as List?)
                  ?.whereType<Map<String, dynamic>>()
                  .toList() ??
              const [];
          final total =
              (data['totalElements'] as num?)?.toInt() ?? items.length;
          if (mounted) {
            setState(() {
              _auditLogs = items;
              _auditTotal = total;
            });
          }
        case _PlatformNavSection.monitoring:
          final data = await api.platformMonitoring();
          if (mounted) setState(() => _monitoring = data);
        case _PlatformNavSection.developerAccess:
          final data = await api.developerAccessStatus();
          if (mounted) setState(() => _devStatus = data);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _selectSection(_PlatformNavSection section, {bool closeDrawer = false}) {
    if (closeDrawer) Navigator.of(context).pop();
    if (_section == section) return;
    setState(() {
      _section = section;
      _error = null;
    });
    _loadSection();
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final user = ref.watch(sessionProvider).user;

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 960;
        final navList = _buildSidebar(
            user?.fullName ?? user?.username ?? 'Platform Admin',
            closeDrawer: !wide);

        return Scaffold(
          backgroundColor: colorScheme.surfaceContainerLowest,
          appBar: AppBar(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(1),
              child: Divider(height: 1, color: colorScheme.outlineVariant),
            ),
            title: Row(
              children: [
                if (wide) ...[
                  const Icon(Icons.admin_panel_settings_rounded,
                      color: _brandBlue),
                  const Gap(10),
                ],
                Flexible(
                  child: Text(
                    _section.label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: _brandBlue,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: _loading ? null : _loadSection,
                icon: const Icon(Icons.refresh_rounded),
              ),
              const Gap(4),
              TextButton.icon(
                onPressed: () {
                  ref.read(sessionProvider.notifier).logout();
                  context.go(AppRoutes.login);
                },
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Sign Out'),
              ),
              const Gap(8),
            ],
          ),
          drawer: wide ? null : Drawer(child: SafeArea(child: navList)),
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                SizedBox(
                  width: 260,
                  child: Material(
                    color: Colors.white,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(color: colorScheme.outlineVariant),
                        ),
                      ),
                      child: navList,
                    ),
                  ),
                ),
              Expanded(
                child: _buildBody(context, wide: wide),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSidebar(String adminName, {required bool closeDrawer}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _brandBlue.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.shield_outlined,
                    color: _brandBlue, size: 22),
              ),
              const Gap(10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'CareSync Platform',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: _brandBlue,
                        fontSize: 15,
                      ),
                    ),
                    Text(
                      'Platform Super Admin · $adminName',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
            children: [
              for (final item in _PlatformNavSection.values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    selected: _section == item,
                    selectedTileColor: _brandBlue.withValues(alpha: 0.1),
                    selectedColor: _brandBlue,
                    leading: Icon(item.icon, size: 20),
                    title: Text(
                      item.label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: _section == item
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                    onTap: () => _selectSection(item, closeDrawer: closeDrawer),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBody(BuildContext context, {required bool wide}) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded,
                  size: 40, color: Theme.of(context).colorScheme.error),
              const Gap(10),
              Text(_error!, textAlign: TextAlign.center),
              const Gap(12),
              FilledButton.icon(
                onPressed: _loadSection,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final horizontalPadding = wide ? 24.0 : 16.0;
    final topPadding = wide ? 20.0 : 16.0;

    return Align(
      alignment: Alignment.topCenter,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          horizontalPadding,
          topPadding,
          horizontalPadding,
          24,
        ),
        child: SizedBox(
          width: double.infinity,
          child: switch (_section) {
            _PlatformNavSection.dashboard => _buildDashboardView(),
            _PlatformNavSection.hospitals =>
              _buildHospitalsView(statusOnly: false),
            _PlatformNavSection.registrations => _buildRegistrationsView(),
            _PlatformNavSection.statuses =>
              _buildHospitalsView(statusOnly: true),
            _PlatformNavSection.subscriptions =>
              _buildSubscriptionsPlaceholder(),
            _PlatformNavSection.configuration => _buildConfigurationView(),
            _PlatformNavSection.admins => _buildAdminsView(),
            _PlatformNavSection.auditLogs => _buildAuditLogsView(),
            _PlatformNavSection.monitoring => _buildMonitoringView(),
            _PlatformNavSection.developerAccess => _buildDeveloperAccessView(),
          },
        ),
      ),
    );
  }

  Widget _buildDashboardView() {
    final d = _dashboard;
    if (d == null) return const SizedBox.shrink();
    final recentHospitals = (d['recentHospitals'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        const [];
    final recentActivities = (d['recentActivities'] as List?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        const [];

    final kpis = [
      (
        'Total Hospitals',
        '${d['totalHospitals'] ?? 0}',
        Icons.domain_rounded,
        Colors.blue
      ),
      (
        'Active Hospitals',
        '${d['activeHospitals'] ?? 0}',
        Icons.check_circle_outline,
        Colors.green
      ),
      (
        'Pending Requests',
        '${d['pendingRegistrations'] ?? 0}',
        Icons.pending_actions_rounded,
        Colors.orange
      ),
      (
        'Suspended',
        '${d['suspendedHospitals'] ?? 0}',
        Icons.pause_circle_outline,
        Colors.deepOrange
      ),
      (
        'Rejected',
        '${d['rejectedRegistrations'] ?? 0}',
        Icons.cancel_outlined,
        Colors.red
      ),
      (
        'Deactivated',
        '${d['deactivatedHospitals'] ?? 0}',
        Icons.block_rounded,
        Colors.blueGrey
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (d['maintenanceMode'] == true) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.amber.shade400),
            ),
            child: const Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange),
                Gap(8),
                Text('Platform Maintenance Mode is currently ENABLED.',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const Gap(14),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final k in kpis)
              SizedBox(
                width: 220,
                child: Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                        color: Theme.of(context).colorScheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(k.$3, color: k.$4, size: 22),
                        const Gap(8),
                        Text(k.$2,
                            style: const TextStyle(
                                fontSize: 26, fontWeight: FontWeight.w800)),
                        Text(k.$1,
                            style: TextStyle(
                                fontSize: 12.5,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        const Gap(20),
        Text('Recently Registered Hospitals',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const Gap(8),
        if (recentHospitals.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No hospitals registered yet.')))
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                for (final h in recentHospitals)
                  ListTile(
                    leading: const Icon(Icons.local_hospital_outlined,
                        color: _brandBlue),
                    title: Text('${h['name'] ?? ''}'),
                    subtitle: Text(
                        'ID: ${h['hospitalId'] ?? 'Pending'} · Code: ${h['code'] ?? ''}'),
                    trailing: _statusChip('${h['status'] ?? ''}'),
                  ),
              ],
            ),
          ),
        const Gap(20),
        Text('Recent Platform Activities',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const Gap(8),
        if (recentActivities.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No recent platform activities.')))
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                for (final a in recentActivities)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      a['result'] == 'SUCCESS'
                          ? Icons.check_circle_outline
                          : Icons.error_outline,
                      size: 18,
                      color:
                          a['result'] == 'SUCCESS' ? Colors.green : Colors.red,
                    ),
                    title: Text('${a['action']} · ${a['targetEntity']}'),
                    subtitle: Text(
                        'By ${a['actorUsername'] ?? 'system'} · ${a['occurredAt'] ?? ''}'),
                    trailing: Text('${a['result'] ?? ''}',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 12)),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildHospitalsView({required bool statusOnly}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 300,
              child: TextField(
                controller: _hospitalSearchCtrl,
                decoration: const InputDecoration(
                  labelText: 'Search name, Hospital ID, or email',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
                onSubmitted: (_) => _loadSection(),
              ),
            ),
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _hospitalStatusFilter,
                decoration:
                    const InputDecoration(labelText: 'Status', isDense: true),
                items: const [
                  DropdownMenuItem(value: '', child: Text('All Statuses')),
                  DropdownMenuItem(value: 'PENDING', child: Text('PENDING')),
                  DropdownMenuItem(
                      value: 'UNDER_REVIEW', child: Text('UNDER_REVIEW')),
                  DropdownMenuItem(value: 'APPROVED', child: Text('APPROVED')),
                  DropdownMenuItem(value: 'ACTIVE', child: Text('ACTIVE')),
                  DropdownMenuItem(
                      value: 'SUSPENDED', child: Text('SUSPENDED')),
                  DropdownMenuItem(value: 'REJECTED', child: Text('REJECTED')),
                  DropdownMenuItem(
                      value: 'DEACTIVATED', child: Text('DEACTIVATED')),
                ],
                onChanged: (v) {
                  setState(() => _hospitalStatusFilter = v ?? '');
                  _loadSection();
                },
              ),
            ),
            FilledButton.icon(
              onPressed: _loadSection,
              icon: const Icon(Icons.search_rounded, size: 18),
              label: const Text('Apply'),
            ),
          ],
        ),
        const Gap(14),
        if (_hospitals.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('No hospitals found.')))
        else
          for (final h in _hospitals)
            Card(
              elevation: 0,
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                    color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${h['name'] ?? ''}',
                            style: const TextStyle(
                                fontWeight: FontWeight.w700, fontSize: 15),
                          ),
                        ),
                        _statusChip('${h['status'] ?? ''}'),
                      ],
                    ),
                    const Gap(4),
                    Text(
                      'Hospital ID: ${h['hospitalId'] ?? 'Pending'} · Code: ${h['code'] ?? ''} · Type: ${h['type'] ?? ''}',
                      style: TextStyle(
                          fontSize: 12.5,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    Text(
                      'Email: ${h['email'] ?? '-'} · Phone: ${h['phone'] ?? '-'}',
                      style: TextStyle(
                          fontSize: 12.5,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                    if (h['statusReason'] != null &&
                        '${h['statusReason']}'.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text('Reason: ${h['statusReason']}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.deepOrange)),
                      ),
                    const Gap(10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (!statusOnly)
                          OutlinedButton.icon(
                            onPressed: () => _showEditHospitalDialog(h),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Edit Profile'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => _showChangeStatusDialog(h),
                          icon: const Icon(Icons.swap_horiz_rounded, size: 16),
                          label: const Text('Change Status'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
      ],
    );
  }

  Future<void> _showEditHospitalDialog(Map<String, dynamic> h) async {
    final nameCtrl = TextEditingController(text: '${h['name'] ?? ''}');
    final phoneCtrl = TextEditingController(text: '${h['phone'] ?? ''}');
    final emailCtrl = TextEditingController(text: '${h['email'] ?? ''}');
    final addressCtrl = TextEditingController(text: '${h['address'] ?? ''}');
    final cityCtrl = TextEditingController(text: '${h['city'] ?? ''}');
    final stateCtrl = TextEditingController(text: '${h['state'] ?? ''}');
    final pinCtrl = TextEditingController(text: '${h['pincode'] ?? ''}');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Hospital Profile'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: nameCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Hospital Name')),
                const Gap(8),
                TextField(
                    controller: phoneCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Official Phone')),
                const Gap(8),
                TextField(
                    controller: emailCtrl,
                    decoration:
                        const InputDecoration(labelText: 'Official Email')),
                const Gap(8),
                TextField(
                    controller: addressCtrl,
                    decoration: const InputDecoration(labelText: 'Address')),
                const Gap(8),
                TextField(
                    controller: cityCtrl,
                    decoration: const InputDecoration(labelText: 'City')),
                const Gap(8),
                TextField(
                    controller: stateCtrl,
                    decoration: const InputDecoration(labelText: 'State')),
                const Gap(8),
                TextField(
                    controller: pinCtrl,
                    decoration: const InputDecoration(labelText: 'PIN Code')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save')),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(backendApiClientProvider).updatePlatformHospitalProfile(
        '${h['hospitalUuid']}',
        {
          'name': nameCtrl.text.trim(),
          'phone': phoneCtrl.text.trim(),
          'email': emailCtrl.text.trim(),
          'address': addressCtrl.text.trim(),
          'city': cityCtrl.text.trim(),
          'state': stateCtrl.text.trim(),
          'pincode': pinCtrl.text.trim(),
        },
      );
      _showSnack('Hospital profile updated.');
      _loadSection();
    } catch (e) {
      _showSnack('$e', isError: true);
    }
  }

  static const List<String> _supportedHospitalStatuses = [
    'PENDING',
    'UNDER_REVIEW',
    'APPROVED',
    'ACTIVE',
    'SUSPENDED',
    'REJECTED',
    'DEACTIVATED',
  ];

  static String _normalizeHospitalStatus(Object? rawStatus) {
    final normalized = rawStatus?.toString().trim().toUpperCase() ?? '';
    return normalized.isEmpty ? 'PENDING' : normalized;
  }

  /// Returns deduplicated allowed status options for the Change Status dialog.
  /// PENDING / UNDER_REVIEW hospitals cannot be transitioned directly to
  /// APPROVED or ACTIVE here so registration approval & provisioning cannot be bypassed.
  static List<String> _allowedStatusOptionsFor(String currentStatus) {
    final options = switch (currentStatus) {
      'PENDING' => const ['PENDING', 'UNDER_REVIEW', 'REJECTED'],
      'UNDER_REVIEW' => const ['UNDER_REVIEW', 'PENDING', 'REJECTED'],
      'APPROVED' => const ['APPROVED', 'ACTIVE', 'SUSPENDED', 'DEACTIVATED'],
      'ACTIVE' => const ['ACTIVE', 'SUSPENDED', 'DEACTIVATED'],
      'SUSPENDED' => const ['SUSPENDED', 'ACTIVE', 'DEACTIVATED'],
      'DEACTIVATED' => const ['DEACTIVATED', 'ACTIVE'],
      'REJECTED' => const ['REJECTED'],
      _ => [currentStatus, ..._supportedHospitalStatuses],
    };
    return options.toSet().toList(growable: false);
  }

  Future<void> _showChangeStatusDialog(Map<String, dynamic> h) async {
    final currentStatus = _normalizeHospitalStatus(h['status']);
    final allowedStatuses = _allowedStatusOptionsFor(currentStatus);
    final result = await showDialog<({String status, String reason})>(
      context: context,
      builder: (_) => _ChangeHospitalStatusDialog(
        hospitalName: '${h['name'] ?? 'Hospital'}',
        currentStatus: currentStatus,
        allowedStatuses: allowedStatuses,
      ),
    );
    if (result == null || !mounted) return;
    try {
      await ref.read(backendApiClientProvider).updatePlatformHospitalStatus(
            '${h['hospitalUuid']}',
            status: result.status,
            reason: result.reason,
          );
      _showSnack('Hospital status updated to ${result.status}.');
      _loadSection();
    } catch (e) {
      _showSnack('$e', isError: true);
    }
  }

  Widget _buildRegistrationsView() {
    if (_pendingRegs.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No pending hospital registration requests.'),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in _pendingRegs)
          Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${r['name'] ?? r['hospitalName'] ?? ''} (${r['code'] ?? ''})',
                          style: const TextStyle(
                              fontWeight: FontWeight.w700, fontSize: 15.5),
                        ),
                      ),
                      _statusChip('${r['status'] ?? 'PENDING'}'),
                    ],
                  ),
                  const Gap(6),
                  Text(
                    'Hospital ID: ${r['hospitalId'] ?? 'Pending'} · Organization: ${r['organizationName'] ?? '-'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Gap(2),
                  Text(
                    'Contact: ${r['firstAdminFullName'] ?? r['adminFullName'] ?? '-'} (${r['firstAdminUsername'] ?? r['adminUsername'] ?? '-'}) · Email: ${r['email'] ?? '-'} · Phone: ${r['phone'] ?? '-'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Gap(2),
                  Text(
                    'Location: ${_formatLocation(r['city'], r['state'])} · Submitted: ${r['submittedAt'] ?? '-'}',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Gap(12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _showRegistrationDetailsDialog(r),
                        icon: const Icon(Icons.visibility_outlined, size: 16),
                        label: const Text('View Details'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _showRegistrationDocumentsDialog(r),
                        icon: const Icon(Icons.description_outlined, size: 16),
                        label: const Text('Review Documents'),
                      ),
                      FilledButton.icon(
                        onPressed: () => _confirmApproveRegistration(r),
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: const Text('Approve'),
                      ),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Theme.of(context).colorScheme.error,
                        ),
                        onPressed: () => _confirmRejectRegistration(r),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('Reject'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showRegistrationDetailsDialog(Map<String, dynamic> r) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${r['name'] ?? r['hospitalName'] ?? 'Registration'}'),
        content: SizedBox(
          width: 440,
          child: SelectableText(
            'Registration ID: ${r['registrationId'] ?? '-'}\n'
            'Status: ${r['status'] ?? 'PENDING'}\n'
            'Hospital ID: ${r['hospitalId'] ?? 'Pending'}\n'
            'Hospital Name: ${r['name'] ?? r['hospitalName'] ?? '-'}\n'
            'Branch Code: ${r['code'] ?? '-'}\n'
            'Type: ${r['type'] ?? '-'}\n'
            'Organization: ${r['organizationName'] ?? '-'}\n'
            'Contact Person: ${r['firstAdminFullName'] ?? r['adminFullName'] ?? '-'}\n'
            'Admin Username: ${r['firstAdminUsername'] ?? r['adminUsername'] ?? '-'}\n'
            'Email: ${r['email'] ?? '-'}\n'
            'Phone: ${r['phone'] ?? '-'}\n'
            'Address: ${r['address'] ?? '-'}\n'
            'City: ${r['city'] ?? '-'}\n'
            'State: ${r['state'] ?? '-'}\n'
            'Tax ID: ${r['taxId'] ?? '-'}\n'
            'Submitted At: ${r['submittedAt'] ?? '-'}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _showRegistrationDocumentsDialog(Map<String, dynamic> r) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Registration Documents'),
        content: SizedBox(
          width: 400,
          child: Text(
            'Registration Reference: ${r['registrationId'] ?? '-'}\n'
            'Tax / Registration ID: ${r['taxId'] ?? 'Not provided'}\n\n'
            'No additional document attachments were uploaded with this registration request.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmApproveRegistration(Map<String, dynamic> r) async {
    final name = '${r['name'] ?? r['hospitalName'] ?? 'this hospital'}';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Approval'),
        content: Text(
          'Approve registration for $name? This will activate the hospital and provision its Hospital Super Admin and starter role accounts.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.check_rounded, size: 16),
            label: const Text('Approve'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(backendApiClientProvider)
          .approveHospitalRegistration('${r['registrationId']}');
      _showSnack('Hospital registration approved and provisioned.');
      _loadSection();
    } catch (e) {
      _showSnack('$e', isError: true);
    }
  }

  Future<void> _confirmRejectRegistration(Map<String, dynamic> r) async {
    final name = '${r['name'] ?? r['hospitalName'] ?? 'this hospital'}';
    final reasonCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Confirm Rejection'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Reject registration for $name? A mandatory reason is required.',
                ),
                const Gap(12),
                TextFormField(
                  controller: reasonCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Rejection Reason *',
                    hintText: 'Explain why this registration is rejected',
                  ),
                  validator: (value) {
                    if (value == null || value.trim().isEmpty) {
                      return 'A rejection reason is required.';
                    }
                    return null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () {
              if (formKey.currentState?.validate() ?? false) {
                Navigator.pop(ctx, true);
              }
            },
            icon: const Icon(Icons.close_rounded, size: 16),
            label: const Text('Reject'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(backendApiClientProvider).rejectHospitalRegistration(
            '${r['registrationId']}',
            reason: reasonCtrl.text.trim(),
          );
      _showSnack('Hospital registration rejected.');
      _loadSection();
    } catch (e) {
      _showSnack('$e', isError: true);
    }
  }

  Widget _buildSubscriptionsPlaceholder() {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: const Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.workspace_premium_outlined, size: 48, color: _brandBlue),
            Gap(12),
            Text('Subscription Management',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            Gap(6),
            Text(
              'Future-ready module. Plans and billing workflows will be enabled once the CareSync subscription model is finalized.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildConfigurationView() {
    final s = _settings ?? const {};
    final nameCtrl =
        TextEditingController(text: '${s['platformName'] ?? 'CareSync HMS'}');
    final logoCtrl =
        TextEditingController(text: '${s['platformLogoUrl'] ?? ''}');
    final emailCtrl = TextEditingController(text: '${s['supportEmail'] ?? ''}');
    final phoneCtrl = TextEditingController(text: '${s['supportPhone'] ?? ''}');
    final annCtrl =
        TextEditingController(text: '${s['globalAnnouncement'] ?? ''}');
    bool maintenance = s['maintenanceMode'] == true;

    return StatefulBuilder(
      builder: (context, setLocal) => Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                  controller: nameCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Platform Name *')),
              const Gap(12),
              TextField(
                  controller: logoCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Platform Logo URL')),
              const Gap(12),
              TextField(
                  controller: emailCtrl,
                  decoration:
                      const InputDecoration(labelText: 'Support Email')),
              const Gap(12),
              TextField(
                  controller: phoneCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Support Contact Number')),
              const Gap(12),
              TextField(
                  controller: annCtrl,
                  maxLines: 2,
                  decoration:
                      const InputDecoration(labelText: 'Global Announcement')),
              const Gap(12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Maintenance Mode'),
                subtitle: const Text(
                    'High-impact setting. Confirmation required before saving.'),
                value: maintenance,
                onChanged: (v) => setLocal(() => maintenance = v),
              ),
              const Gap(14),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.icon(
                  onPressed: () async {
                    if (maintenance) {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Confirm Maintenance Mode'),
                          content: const Text(
                              'Enable global platform maintenance mode?'),
                          actions: [
                            TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('Cancel')),
                            FilledButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Confirm')),
                          ],
                        ),
                      );
                      if (ok != true) return;
                    }
                    try {
                      await ref
                          .read(backendApiClientProvider)
                          .updatePlatformSettings({
                        'platformName': nameCtrl.text.trim(),
                        'platformLogoUrl': logoCtrl.text.trim(),
                        'supportEmail': emailCtrl.text.trim(),
                        'supportPhone': phoneCtrl.text.trim(),
                        'globalAnnouncement': annCtrl.text.trim(),
                        'maintenanceMode': maintenance,
                      });
                      _showSnack('Platform configuration saved.');
                      _loadSection();
                    } catch (e) {
                      _showSnack('$e', isError: true);
                    }
                  },
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Save Settings'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAdminsView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.icon(
            onPressed: _showCreateAdminDialog,
            icon: const Icon(Icons.person_add_outlined, size: 18),
            label: const Text('Create Platform Admin'),
          ),
        ),
        const Gap(12),
        for (final a in _admins)
          Card(
            elevation: 0,
            margin: const EdgeInsets.only(bottom: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: ListTile(
              leading: const Icon(Icons.admin_panel_settings_outlined,
                  color: _brandBlue),
              title: Text('${a['fullName']} (${a['username']})'),
              subtitle: Text('Role: ${a['role']} · Active: ${a['active']}'),
              trailing: Wrap(
                spacing: 6,
                children: [
                  OutlinedButton(
                    onPressed: () async {
                      try {
                        await ref
                            .read(backendApiClientProvider)
                            .revokePlatformAdminSessions(a['id'] as int);
                        _showSnack('Sessions revoked.');
                      } catch (e) {
                        _showSnack('$e', isError: true);
                      }
                    },
                    child: const Text('Revoke Sessions'),
                  ),
                  if (a['active'] == true)
                    TextButton(
                      onPressed: () async {
                        try {
                          await ref
                              .read(backendApiClientProvider)
                              .deactivatePlatformAdmin(a['id'] as int);
                          _showSnack('Admin deactivated.');
                          _loadSection();
                        } catch (e) {
                          _showSnack('$e', isError: true);
                        }
                      },
                      child: const Text('Deactivate'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showCreateAdminDialog() async {
    final userCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Create Platform Admin'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(labelText: 'Full Name *')),
              const Gap(8),
              TextField(
                  controller: userCtrl,
                  decoration: const InputDecoration(labelText: 'Username *')),
              const Gap(8),
              TextField(
                  controller: passCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                      labelText: 'Password (6+ chars, max 72 UTF-8 bytes) *')),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(backendApiClientProvider).createPlatformAdmin(
            username: userCtrl.text.trim(),
            password: passCtrl.text,
            fullName: nameCtrl.text.trim(),
          );
      _showSnack('Platform Admin created.');
      _loadSection();
    } catch (e) {
      _showSnack('$e', isError: true);
    }
  }

  Widget _buildAuditLogsView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 280,
              child: TextField(
                controller: _auditSearchCtrl,
                decoration: const InputDecoration(
                  labelText: 'Search actor, action, target',
                  prefixIcon: Icon(Icons.search_rounded),
                  isDense: true,
                ),
                onSubmitted: (_) {
                  _auditPage = 0;
                  _loadSection();
                },
              ),
            ),
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<String>(
                initialValue: _auditResultFilter,
                decoration:
                    const InputDecoration(labelText: 'Result', isDense: true),
                items: const [
                  DropdownMenuItem(value: '', child: Text('All')),
                  DropdownMenuItem(value: 'SUCCESS', child: Text('SUCCESS')),
                  DropdownMenuItem(value: 'FAILURE', child: Text('FAILURE')),
                  DropdownMenuItem(value: 'BLOCKED', child: Text('BLOCKED')),
                ],
                onChanged: (v) {
                  setState(() {
                    _auditResultFilter = v ?? '';
                    _auditPage = 0;
                  });
                  _loadSection();
                },
              ),
            ),
            FilledButton.icon(
              onPressed: _loadSection,
              icon: const Icon(Icons.search_rounded, size: 18),
              label: const Text('Filter'),
            ),
          ],
        ),
        const Gap(12),
        if (_auditLogs.isEmpty)
          const Card(
              child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('No audit logs found.')))
        else
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant),
            ),
            child: Column(
              children: [
                for (final l in _auditLogs)
                  ListTile(
                    dense: true,
                    title: Text(
                        '${l['action']} · ${l['targetEntity']} (${l['result']})'),
                    subtitle: Text(
                      '${l['actorUsername'] ?? 'system'} · ${l['occurredAt'] ?? ''}'
                      '${l['reason'] != null ? ' · Reason: ${l['reason']}' : ''}',
                    ),
                    onTap: () => showDialog(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text('${l['action']}'),
                        content: SelectableText(
                          'Actor: ${l['actorUsername']} (${l['actorRole']})\n'
                          'Target: ${l['targetEntity']} / ${l['targetId']}\n'
                          'Result: ${l['result']}\n'
                          'Previous: ${l['previousValue'] ?? '-'}\n'
                          'New: ${l['newValue'] ?? '-'}\n'
                          'Reason: ${l['reason'] ?? '-'}\n'
                          'Timestamp: ${l['occurredAt']}',
                        ),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(ctx),
                              child: const Text('Close')),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        const Gap(10),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Total records: $_auditTotal'),
            Row(
              children: [
                TextButton(
                  onPressed: _auditPage > 0
                      ? () {
                          setState(() => _auditPage--);
                          _loadSection();
                        }
                      : null,
                  child: const Text('Previous'),
                ),
                TextButton(
                  onPressed: (_auditPage + 1) * 20 < _auditTotal
                      ? () {
                          setState(() => _auditPage++);
                          _loadSection();
                        }
                      : null,
                  child: const Text('Next'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMonitoringView() {
    final m = _monitoring;
    if (m == null) return const SizedBox.shrink();
    final rows = [
      ('Overall Status', '${m['status']}'),
      ('Database Connectivity', '${m['databaseStatus']}'),
      ('API Status', '${m['apiStatus']}'),
      ('Application Version', '${m['applicationVersion']}'),
      ('Maintenance Mode', m['maintenanceMode'] == true ? 'ENABLED' : 'OFF'),
      ('Server Time', '${m['serverTime']}'),
    ];
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
      ),
      child: Column(
        children: [
          for (final r in rows)
            ListTile(
              title: Text(r.$1,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: Text(r.$2,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
        ],
      ),
    );
  }

  Widget _buildDeveloperAccessView() {
    final d = _devStatus ?? const {};
    final currentPinCtrl = TextEditingController();
    final newUserCtrl = TextEditingController();
    final newPinCtrl = TextEditingController();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side:
                BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Configuration Status: ${d['configured'] == true ? 'PROVISIONED' : 'NOT PROVISIONED'}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const Gap(4),
                Text('Current Username: ${d['username'] ?? '-'}'),
                Text('PIN: •••••• (never displayed)'),
                Text('Last Updated: ${d['updatedAt'] ?? '-'}'),
              ],
            ),
          ),
        ),
        const Gap(14),
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side:
                BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Update Developer Access Credentials',
                    style:
                        TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Gap(10),
                TextField(
                  controller: currentPinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                    labelText: 'Current Developer PIN (6 digits) *',
                  ),
                ),
                const Gap(10),
                TextField(
                  controller: newUserCtrl,
                  decoration: const InputDecoration(
                      labelText: 'New Developer Username (optional)'),
                ),
                const Gap(10),
                TextField(
                  controller: newPinCtrl,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: const InputDecoration(
                      labelText: 'New Developer PIN (6 digits, optional)'),
                ),
                const Gap(14),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.icon(
                    onPressed: () async {
                      try {
                        await ref
                            .read(backendApiClientProvider)
                            .updateDeveloperCredentials(
                              currentPin: currentPinCtrl.text,
                              newUsername: newUserCtrl.text.trim(),
                              newPin: newPinCtrl.text,
                            );
                        _showSnack('Developer credentials updated.');
                        _loadSection();
                      } catch (e) {
                        _showSnack('$e', isError: true);
                      }
                    },
                    icon: const Icon(Icons.key_rounded, size: 18),
                    label: const Text('Update Credentials'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _formatLocation(Object? city, Object? state) {
    final parts = [city, state]
        .map((v) => v?.toString().trim() ?? '')
        .where((v) => v.isNotEmpty)
        .toList();
    return parts.isEmpty ? '-' : parts.join(', ');
  }

  Widget _statusChip(String status) {
    final color = switch (status.toUpperCase()) {
      'ACTIVE' || 'APPROVED' => Colors.green,
      'PENDING' || 'UNDER_REVIEW' => Colors.orange,
      'SUSPENDED' => Colors.deepOrange,
      'REJECTED' || 'DEACTIVATED' => Colors.red,
      _ => Colors.blueGrey,
    };
    return Chip(
      label: Text(status,
          style: TextStyle(
              color: color.shade900,
              fontSize: 11,
              fontWeight: FontWeight.w700)),
      backgroundColor: color.withValues(alpha: 0.12),
      side: BorderSide(color: color.withValues(alpha: 0.4)),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _ChangeHospitalStatusDialog extends StatefulWidget {
  const _ChangeHospitalStatusDialog({
    required this.hospitalName,
    required this.currentStatus,
    required this.allowedStatuses,
  });

  final String hospitalName;
  final String currentStatus;
  final List<String> allowedStatuses;

  @override
  State<_ChangeHospitalStatusDialog> createState() =>
      _ChangeHospitalStatusDialogState();
}

class _ChangeHospitalStatusDialogState
    extends State<_ChangeHospitalStatusDialog> {
  static const _reasonRequiredStatuses = {
    'SUSPENDED',
    'REJECTED',
    'DEACTIVATED',
  };

  late String _selected;
  final _reasonCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selected = widget.allowedStatuses.contains(widget.currentStatus)
        ? widget.currentStatus
        : widget.allowedStatuses.first;
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final requiresApprovalWorkflow = widget.currentStatus == 'PENDING' ||
        widget.currentStatus == 'UNDER_REVIEW';
    final reasonRequired = _reasonRequiredStatuses.contains(_selected);
    final hasReason = _reasonCtrl.text.trim().isNotEmpty;
    final canSubmit = !reasonRequired || hasReason;

    return AlertDialog(
      title: Text('Update Status · ${widget.hospitalName}'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _selected,
              decoration: const InputDecoration(labelText: 'New Status'),
              items: [
                for (final status in widget.allowedStatuses)
                  DropdownMenuItem(value: status, child: Text(status)),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() => _selected = v);
              },
            ),
            if (requiresApprovalWorkflow) ...[
              const Gap(8),
              Text(
                'To approve and provision accounts for this hospital, use Registration Requests.',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const Gap(10),
            TextField(
              controller: _reasonCtrl,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText:
                    'Reason (required for Suspended/Rejected/Deactivated)',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: canSubmit
              ? () => Navigator.pop(
                    context,
                    (status: _selected, reason: _reasonCtrl.text.trim()),
                  )
              : null,
          child: const Text('Update'),
        ),
      ],
    );
  }
}
