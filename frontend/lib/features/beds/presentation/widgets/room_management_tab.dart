import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/providers/tenant_scope.dart';
import 'package:hospital_management/data/models/bed_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/repositories/facility_repository.dart';

/// Room CRUD tab embedded in the Bed Board's Manage Wards & Rooms dialog.
class RoomManagementTab extends ConsumerStatefulWidget {
  const RoomManagementTab({super.key});

  @override
  ConsumerState<RoomManagementTab> createState() => _RoomManagementTabState();
}

class _RoomManagementTabState extends ConsumerState<RoomManagementTab> {
  static const _roomTypes = <String>[
    'General',
    'Private',
    'Semi-Private',
    'ICU',
    'Emergency',
  ];

  final _formKey = GlobalKey<FormState>();
  final _roomNumber = TextEditingController();
  final _floor = TextEditingController();
  final _description = TextEditingController();
  List<WardModel> _wards = const [];
  List<WardModel> _allWards = const [];
  List<RoomModel> _rooms = const [];
  int? _selectedWardId;
  String _roomType = 'General';
  RoomModel? _editing;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _roomNumber.dispose();
    _floor.dispose();
    _description.dispose();
    super.dispose();
  }

  String _hospitalKey() => TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider),
      );

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final guard = TenantRequestGuard(_hospitalKey());
      final repo = ref.read(facilityRepositoryProvider);
      final allWards = await repo.listWards();
      final rooms = await repo.listRooms();
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider)) || !mounted)
        return;
      final wards =
          allWards.where((ward) => ward.isActive).toList(growable: false);
      setState(() {
        _allWards = allWards;
        _wards = wards;
        _rooms = rooms;
        if (_selectedWardId != null &&
            !wards.any((w) => w.id == _selectedWardId)) {
          _selectedWardId = null;
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _friendlyError(Object error) {
    if (error is BackendApiException) {
      if (error.statusCode == 401)
        return 'Your session has expired. Please sign in again.';
      if (error.statusCode == 403)
        return 'Your hospital account does not have permission to manage rooms.';
      if (error.statusCode == 404)
        return 'The selected ward or room could not be found. Refresh and try again.';
      if (error.statusCode == 409)
        return 'Room number already exists, or the selected ward is inactive.';
      return error.message;
    }
    return error.toString();
  }

  void _resetForm() {
    _roomNumber.clear();
    _floor.clear();
    _description.clear();
    _selectedWardId = null;
    _roomType = 'General';
    _editing = null;
  }

  void _edit(RoomModel room) {
    setState(() {
      _editing = room;
      _roomNumber.text = room.roomNumber;
      _floor.text = room.floor;
      _description.text = room.description;
      _selectedWardId =
          _wards.any((ward) => ward.id == room.wardId) ? room.wardId : null;
      _roomType =
          _roomTypes.contains(room.roomType) ? room.roomType : 'General';
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _saving) return;
    final wardId = _selectedWardId;
    if (wardId == null) return;
    final wasEditing = _editing != null;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final guard = TenantRequestGuard(_hospitalKey());
      final repo = ref.read(facilityRepositoryProvider);
      final selectedWard = _wards.firstWhere((w) => w.id == wardId);
      if (_editing == null) {
        await repo.createRoom(
          ward: selectedWard,
          roomNumber: _roomNumber.text,
          roomType: _roomType,
          floor: _floor.text,
          description: _description.text,
        );
      } else {
        await repo.updateRoom(
          room: _editing!,
          ward: selectedWard,
          roomNumber: _roomNumber.text,
          roomType: _roomType,
          floor: _floor.text,
          description: _description.text,
        );
      }
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider)) || !mounted)
        return;
      setState(_resetForm);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(wasEditing
              ? 'Room updated successfully.'
              : 'Room created successfully.'),
        ));
      }
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _toggle(RoomModel room, bool active) async {
    try {
      final guard = TenantRequestGuard(_hospitalKey());
      await ref
          .read(facilityRepositoryProvider)
          .setRoomActive(room: room, active: active);
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider)) || !mounted)
        return;
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _friendlyError(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wardNames = {for (final ward in _allWards) ward.id: ward.name};
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Card(
          elevation: 0,
          color: colors.surfaceContainerLow,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Form(
              key: _formKey,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_editing == null ? 'Add Room' : 'Edit Room',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const Gap(10),
                    DropdownButtonFormField<int>(
                      initialValue: _selectedWardId,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Ward *'),
                      hint: const Text('Select Ward'),
                      items: _wards
                          .map((ward) => DropdownMenuItem<int>(
                                value: ward.id,
                                child: Text(ward.name,
                                    overflow: TextOverflow.ellipsis),
                              ))
                          .toList(growable: false),
                      validator: (value) =>
                          value == null ? 'Please select an active ward' : null,
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _selectedWardId = value),
                    ),
                    const Gap(8),
                    TextFormField(
                      controller: _roomNumber,
                      maxLength: 30,
                      textCapitalization: TextCapitalization.characters,
                      decoration: const InputDecoration(
                          labelText: 'Room number *', counterText: ''),
                      validator: (value) =>
                          value == null || value.trim().isEmpty
                              ? 'Room number is required'
                              : value.trim().length > 30
                                  ? 'Maximum 30 characters'
                                  : null,
                    ),
                    const Gap(8),
                    DropdownButtonFormField<String>(
                      initialValue: _roomType,
                      isExpanded: true,
                      decoration:
                          const InputDecoration(labelText: 'Room type *'),
                      items: _roomTypes
                          .map((type) =>
                              DropdownMenuItem(value: type, child: Text(type)))
                          .toList(),
                      onChanged: _saving
                          ? null
                          : (value) {
                              if (value != null)
                                setState(() => _roomType = value);
                            },
                    ),
                    const Gap(8),
                    Row(children: [
                      Expanded(
                          child: TextFormField(
                        controller: _floor,
                        maxLength: 50,
                        decoration: const InputDecoration(
                            labelText: 'Floor',
                            counterText: '',
                            hintText: 'e.g. Floor 1'),
                      )),
                      const Gap(10),
                      Expanded(
                          child: TextFormField(
                        controller: _description,
                        maxLength: 500,
                        decoration: const InputDecoration(
                            labelText: 'Description', counterText: ''),
                      )),
                    ]),
                    const Gap(8),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (_editing != null)
                        TextButton(
                            onPressed:
                                _saving ? null : () => setState(_resetForm),
                            child: const Text('Cancel edit')),
                      FilledButton.icon(
                        onPressed: _saving || _wards.isEmpty ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Icon(_editing == null ? Icons.add : Icons.check,
                                size: 18),
                        label: Text(
                            _editing == null ? 'Create Room' : 'Save Changes'),
                      ),
                    ]),
                    if (_wards.isEmpty && !_loading)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                            'No active wards available. Please create or activate a ward first.'),
                      ),
                  ]),
            ),
          ),
        ),
        const Gap(10),
        const Text('Existing Rooms',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
                        style: TextStyle(color: colors.onErrorContainer))),
                IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
              ]),
            ),
          ),
        if (_loading)
          const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()))
        else if (_rooms.isEmpty)
          const Padding(
              padding: EdgeInsets.all(24),
              child: Center(
                  child: Text('No rooms found. Create your first room above.')))
        else
          ..._rooms.map((room) => ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                leading: Icon(Icons.meeting_room_outlined,
                    color: room.active ? colors.primary : colors.outline),
                title: Text(room.roomNumber,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                    '${wardNames[room.wardId] ?? 'Ward #${room.wardId}'} • ${room.roomType}${room.floor.isNotEmpty ? ' • ${room.floor}' : ''}${room.isPendingSync ? ' • Pending sync' : ''}${room.description.isNotEmpty ? '\n${room.description}' : ''}'),
                isThreeLine: room.description.isNotEmpty,
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: 'Edit room',
                      onPressed: () => _edit(room),
                      icon: const Icon(Icons.edit_outlined)),
                  Switch(
                      value: room.active,
                      onChanged: (value) => _toggle(room, value)),
                ]),
              )),
      ],
    );
  }
}
