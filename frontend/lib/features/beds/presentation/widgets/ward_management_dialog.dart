import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/repositories/facility_repository.dart';
import 'package:hospital_management/features/beds/presentation/widgets/room_management_tab.dart';

/// Ward tab for the Bed Board's Manage Wards & Rooms workflow.
/// Room management intentionally remains a Phase 2 deliverable.
class WardManagementDialog extends ConsumerStatefulWidget {
  const WardManagementDialog({super.key});

  @override
  ConsumerState<WardManagementDialog> createState() =>
      _WardManagementDialogState();
}

class _WardManagementDialogState extends ConsumerState<WardManagementDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _description = TextEditingController();
  List<WardModel> _wards = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  WardModel? _editing;
  int _selectedTab = 0;

  @override
  void initState() {
    super.initState();
    _loadWards();
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _description.dispose();
    super.dispose();
  }

  String _hospitalKey() => TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider),
      );

  Future<void> _loadWards() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final key = _hospitalKey();
      final guard = TenantRequestGuard(key);
      final wards = await ref.read(facilityRepositoryProvider).listWards();
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
      if (!mounted) return;
      setState(() => _wards = wards);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _friendlyError(Object error) {
    if (error is BackendApiException) {
      if (error.statusCode == 403) {
        return 'Your hospital account does not have permission to manage wards.';
      }
      if (error.statusCode == 409)
        return 'A ward with this name or code already exists.';
      if (error.statusCode == 401)
        return 'Your session has expired. Please sign in again.';
      return error.message;
    }
    return error.toString();
  }

  void _resetForm() {
    _name.clear();
    _code.clear();
    _description.clear();
    _editing = null;
  }

  void _editWard(WardModel ward) {
    setState(() {
      _editing = ward;
      _name.text = ward.name;
      _code.text = ward.wardCode;
      _description.text = ward.description;
    });
  }

  Future<void> _saveWard() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    final wasEditing = _editing != null;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final key = _hospitalKey();
      final guard = TenantRequestGuard(key);
      final repo = ref.read(facilityRepositoryProvider);
      if (_editing == null) {
        await repo.createWard(
          name: _name.text,
          wardCode: _code.text,
          description: _description.text,
        );
      } else {
        await repo.updateWard(
          ward: _editing!,
          name: _name.text,
          wardCode: _code.text,
          description: _description.text,
        );
      }
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider)) || !mounted)
        return;
      _resetForm();
      await _loadWards();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(wasEditing
              ? 'Ward updated successfully.'
              : 'Ward created successfully.'),
        ));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggleWard(WardModel ward, bool active) async {
    try {
      final key = _hospitalKey();
      final guard = TenantRequestGuard(key);
      await ref.read(facilityRepositoryProvider).setWardActive(
            ward: ward,
            active: active,
          );
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider)) || !mounted)
        return;
      await _loadWards();
    } catch (error) {
      if (mounted) {
        setState(() => _error = _friendlyError(error));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 840, maxHeight: 760),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Manage Wards & Rooms',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              const Gap(18),
              Row(children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _selectedTab = 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: _selectedTab == 0
                            ? colors.primaryContainer.withValues(alpha: .55)
                            : colors.surfaceContainerHighest
                                .withValues(alpha: .25),
                        borderRadius: BorderRadius.circular(8),
                        border: _selectedTab == 0
                            ? Border(
                                bottom:
                                    BorderSide(color: colors.primary, width: 3))
                            : null,
                      ),
                      child: Column(children: [
                        Icon(Icons.apartment,
                            color: _selectedTab == 0 ? colors.primary : null),
                        const Gap(4),
                        Text('Wards',
                            style: TextStyle(
                              color: _selectedTab == 0 ? colors.primary : null,
                              fontWeight: _selectedTab == 0
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            )),
                      ]),
                    ),
                  ),
                ),
                const Gap(12),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => setState(() => _selectedTab = 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: _selectedTab == 1
                            ? colors.primaryContainer.withValues(alpha: .55)
                            : colors.surfaceContainerHighest
                                .withValues(alpha: .25),
                        borderRadius: BorderRadius.circular(8),
                        border: _selectedTab == 1
                            ? Border(
                                bottom:
                                    BorderSide(color: colors.primary, width: 3))
                            : null,
                      ),
                      child: Column(children: [
                        Icon(Icons.meeting_room_outlined,
                            color: _selectedTab == 1 ? colors.primary : null),
                        const Gap(4),
                        Text('Rooms',
                            style: TextStyle(
                              color: _selectedTab == 1 ? colors.primary : null,
                              fontWeight: _selectedTab == 1
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            )),
                      ]),
                    ),
                  ),
                ),
              ]),
              const Divider(height: 18),
              Expanded(
                child: _selectedTab == 0
                    ? ListView(
                        children: [
                          Card(
                            elevation: 0,
                            color: colors.surfaceContainerLow,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Form(
                                key: _formKey,
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                          _editing == null
                                              ? 'Add Ward'
                                              : 'Edit Ward',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w600)),
                                      const Gap(10),
                                      TextFormField(
                                        controller: _name,
                                        maxLength: 100,
                                        decoration: const InputDecoration(
                                            labelText: 'Ward name *',
                                            counterText: ''),
                                        validator: (value) => value == null ||
                                                value.trim().isEmpty
                                            ? 'Ward name is required'
                                            : null,
                                      ),
                                      const Gap(8),
                                      TextFormField(
                                        controller: _code,
                                        maxLength: 30,
                                        textCapitalization:
                                            TextCapitalization.characters,
                                        decoration: const InputDecoration(
                                            labelText: 'Ward code *',
                                            counterText: ''),
                                        validator: (value) => value == null ||
                                                value.trim().isEmpty
                                            ? 'Ward code is required'
                                            : null,
                                      ),
                                      const Gap(8),
                                      TextFormField(
                                        controller: _description,
                                        maxLength: 500,
                                        maxLines: 2,
                                        decoration: const InputDecoration(
                                            labelText: 'Description (optional)',
                                            counterText: ''),
                                      ),
                                      const Gap(8),
                                      Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.end,
                                          children: [
                                            if (_editing != null)
                                              TextButton(
                                                  onPressed: _saving
                                                      ? null
                                                      : () =>
                                                          setState(_resetForm),
                                                  child: const Text(
                                                      'Cancel edit')),
                                            FilledButton.icon(
                                              onPressed:
                                                  _saving ? null : _saveWard,
                                              icon: _saving
                                                  ? const SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child:
                                                          CircularProgressIndicator(
                                                              strokeWidth: 2))
                                                  : Icon(
                                                      _editing == null
                                                          ? Icons.add
                                                          : Icons.check,
                                                      size: 18),
                                              label: Text(_editing == null
                                                  ? 'Create Ward'
                                                  : 'Save Changes'),
                                            ),
                                          ]),
                                    ]),
                              ),
                            ),
                          ),
                          const Gap(10),
                          const Text('Existing Wards',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w600)),
                          const Gap(8),
                          if (_error != null)
                            Material(
                              color: colors.errorContainer,
                              borderRadius: BorderRadius.circular(10),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(children: [
                                  Expanded(
                                      child: Text(_error!,
                                          style: TextStyle(
                                              color: colors.onErrorContainer))),
                                  IconButton(
                                      onPressed: _loadWards,
                                      icon: const Icon(Icons.refresh)),
                                ]),
                              ),
                            ),
                          if (_loading)
                            const Padding(
                                padding: EdgeInsets.all(28),
                                child:
                                    Center(child: CircularProgressIndicator()))
                          else if (_wards.isEmpty)
                            const Padding(
                                padding: EdgeInsets.all(24),
                                child: Center(
                                    child: Text(
                                        'No wards found. Create your first ward above.')))
                          else
                            ..._wards.map((ward) => ListTile(
                                  contentPadding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                  title: Text(ward.name,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w500)),
                                  subtitle: Text(
                                      'Code: ${ward.wardCode}  •  ID: ${ward.id}${ward.isPendingSync ? '  •  Pending sync' : ''}${ward.description.isNotEmpty ? '\n${ward.description}' : ''}'),
                                  isThreeLine: ward.description.isNotEmpty,
                                  leading: Icon(Icons.local_hospital_outlined,
                                      color: ward.isActive
                                          ? colors.primary
                                          : colors.outline),
                                  trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                            tooltip: 'Edit ward',
                                            onPressed: () => _editWard(ward),
                                            icon: const Icon(
                                                Icons.edit_outlined)),
                                        Switch(
                                            value: ward.isActive,
                                            onChanged: (value) =>
                                                _toggleWard(ward, value)),
                                      ]),
                                )),
                        ],
                      )
                    : const RoomManagementTab(),
              ),
              const Gap(8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
