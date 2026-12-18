import 'package:flutter/material.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_remote_repository.dart';

/// Dialog for inspecting and configuring a doctor's recurring weekly schedules,
/// leave/block exceptions, and computed availability slots via `/api/v1/doctors`.
class DoctorScheduleDialog extends StatefulWidget {
  const DoctorScheduleDialog({
    super.key,
    required this.repository,
    required this.doctorUuid,
    required this.doctorName,
    required this.canManage,
    this.initialDate,
  });

  final HmsRemoteRepository repository;
  final String doctorUuid;
  final String doctorName;
  final bool canManage;
  final DateTime? initialDate;

  @override
  State<DoctorScheduleDialog> createState() => _DoctorScheduleDialogState();
}

class _DoctorScheduleDialogState extends State<DoctorScheduleDialog> {
  static const List<String> _weekdayNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  List<Map<String, dynamic>> _schedules = const [];
  List<Map<String, dynamic>> _exceptions = const [];
  List<Map<String, dynamic>> _slots = const [];
  late DateTime _previewDate;
  bool _loading = true;
  bool _changed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final base = widget.initialDate ?? DateTime.now();
    _previewDate = DateUtils.dateOnly(base);
    _load();
  }

  static String _formatDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await Future.wait([
        widget.repository.doctorSchedules(widget.doctorUuid),
        widget.repository.doctorScheduleExceptions(widget.doctorUuid),
        widget.repository.doctorAvailability(widget.doctorUuid, _previewDate),
      ]);
      if (!mounted) return;
      setState(() {
        _schedules = result[0];
        _exceptions = result[1];
        _slots = result[2];
        _loading = false;
      });
    } on BackendApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Doctor schedule information could not be loaded.';
        _loading = false;
      });
    }
  }

  Future<void> _toggleSchedule(Map<String, dynamic> schedule) async {
    try {
      await widget.repository.updateDoctorSchedule(
        widget.doctorUuid,
        schedule['id'].toString(),
        {
          'dayOfWeek': schedule['dayOfWeek'],
          'startTime': schedule['startTime'],
          'endTime': schedule['endTime'],
          'slotMinutes': schedule['slotMinutes'],
          'effectiveFrom': schedule['effectiveFrom'],
          'effectiveUntil': schedule['effectiveUntil'],
          'active': schedule['active'] != true,
        },
      );
      _changed = true;
      await _load();
    } on BackendApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _toggleException(Map<String, dynamic> exception) async {
    try {
      await widget.repository.updateDoctorScheduleException(
        widget.doctorUuid,
        exception['id'].toString(),
        {
          'date': exception['date'],
          'type': exception['type'],
          'startTime': exception['startTime'],
          'endTime': exception['endTime'],
          'reason': exception['reason'],
          'active': exception['active'] != true,
        },
      );
      _changed = true;
      await _load();
    } on BackendApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _addOrEditSchedule([Map<String, dynamic>? existing]) async {
    final body = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ScheduleEditorDialog(
        existing: existing,
        defaultDay: _previewDate.weekday,
        defaultEffectiveFrom: _formatDate(_previewDate),
      ),
    );
    if (body == null) return;
    try {
      if (existing == null) {
        await widget.repository.createDoctorSchedule(widget.doctorUuid, body);
      } else {
        await widget.repository.updateDoctorSchedule(
          widget.doctorUuid,
          existing['id'].toString(),
          body,
        );
      }
      _changed = true;
      await _load();
    } on BackendApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _addException() async {
    final body = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ExceptionEditorDialog(
        defaultDate: _formatDate(_previewDate),
      ),
    );
    if (body == null) return;
    try {
      await widget.repository.createDoctorScheduleException(
        widget.doctorUuid,
        body,
      );
      _changed = true;
      await _load();
    } on BackendApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('${widget.doctorName} — Schedules & Availability'),
      content: SizedBox(
        width: 580,
        child: _loading
            ? const SizedBox(
                height: 160,
                child: Center(child: CircularProgressIndicator()),
              )
            : SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_error != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          _error!,
                          style: TextStyle(color: colorScheme.onErrorContainer),
                        ),
                      ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Recurring Weekly Schedules',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (widget.canManage)
                          FilledButton.icon(
                            onPressed: _addOrEditSchedule,
                            icon: const Icon(Icons.add, size: 16),
                            label: const Text('Add Schedule'),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_schedules.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No recurring schedules configured for this doctor.',
                        ),
                      )
                    else
                      ..._schedules.map((s) {
                        final dayIndex =
                            ((s['dayOfWeek'] as num?)?.toInt() ?? 1) - 1;
                        final dayLabel = (dayIndex >= 0 && dayIndex < 7)
                            ? _weekdayNames[dayIndex]
                            : 'Day ${dayIndex + 1}';
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '$dayLabel · ${s['startTime']}–${s['endTime']} (${s['slotMinutes']} min)',
                          ),
                          subtitle: Text(
                            'Effective from ${s['effectiveFrom']}${s['effectiveUntil'] != null ? ' until ${s['effectiveUntil']}' : ''}',
                          ),
                          trailing: widget.canManage
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Edit Schedule',
                                      onPressed: () => _addOrEditSchedule(s),
                                      icon: const Icon(Icons.edit, size: 18),
                                    ),
                                    Switch(
                                      value: s['active'] == true,
                                      onChanged: (_) => _toggleSchedule(s),
                                    ),
                                  ],
                                )
                              : Text(
                                  s['active'] == true ? 'Active' : 'Inactive',
                                ),
                        );
                      }),
                    const Divider(height: 24),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Schedule Exceptions (Leave / Blocked)',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        if (widget.canManage)
                          TextButton.icon(
                            onPressed: _addException,
                            icon: const Icon(Icons.event_busy, size: 16),
                            label: const Text('Add Exception'),
                          ),
                      ],
                    ),
                    if (_exceptions.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Text('No leave or block exceptions.'),
                      )
                    else
                      ..._exceptions.map(
                        (e) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${e['date']} · ${e['type']} ${e['startTime'] ?? 'Full day'}${e['endTime'] != null ? '–${e['endTime']}' : ''}',
                          ),
                          subtitle: Text(e['reason']?.toString() ?? ''),
                          trailing: widget.canManage
                              ? Switch(
                                  value: e['active'] == true,
                                  onChanged: (_) => _toggleException(e),
                                )
                              : Text(
                                  e['active'] == true ? 'Active' : 'Inactive',
                                ),
                        ),
                      ),
                    const Divider(height: 24),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Available Slots on ${_formatDate(_previewDate)} (Hospital Timezone)',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: _previewDate,
                              firstDate: DateUtils.dateOnly(DateTime.now()),
                              lastDate: DateTime.now()
                                  .add(const Duration(days: 365)),
                            );
                            if (picked != null) {
                              _previewDate = DateUtils.dateOnly(picked);
                              await _load();
                            }
                          },
                          child: const Text('Change Date'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_slots.isEmpty)
                      const Text(
                        '0 available slots on this date.',
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _slots
                            .map(
                              (slot) => Chip(
                                label: Text(
                                  '${slot['localStartTime']}–${slot['localEndTime']}',
                                ),
                              ),
                            )
                            .toList(),
                      ),
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, _changed),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _ScheduleEditorDialog extends StatefulWidget {
  const _ScheduleEditorDialog({
    required this.existing,
    required this.defaultDay,
    required this.defaultEffectiveFrom,
  });

  final Map<String, dynamic>? existing;
  final int defaultDay;
  final String defaultEffectiveFrom;

  @override
  State<_ScheduleEditorDialog> createState() => _ScheduleEditorDialogState();
}

class _ScheduleEditorDialogState extends State<_ScheduleEditorDialog> {
  static const List<String> _weekdayNames = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  final _form = GlobalKey<FormState>();
  late int _day;
  late int _slotMinutes;
  late final TextEditingController _start;
  late final TextEditingController _end;
  late final TextEditingController _effectiveFrom;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _day = (existing?['dayOfWeek'] as num?)?.toInt() ?? widget.defaultDay;
    _slotMinutes = (existing?['slotMinutes'] as num?)?.toInt() ?? 20;
    _start = TextEditingController(
      text: (existing?['startTime']?.toString() ?? '09:00').substring(0, 5),
    );
    _end = TextEditingController(
      text: (existing?['endTime']?.toString() ?? '17:00').substring(0, 5),
    );
    _effectiveFrom = TextEditingController(
      text:
          existing?['effectiveFrom']?.toString() ?? widget.defaultEffectiveFrom,
    );
  }

  @override
  void dispose() {
    _start.dispose();
    _end.dispose();
    _effectiveFrom.dispose();
    super.dispose();
  }

  static String? _validateTimeText(String? v) {
    final value = v?.trim() ?? '';
    return RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(value)
        ? null
        : 'Enter HH:mm (24h)';
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    return AlertDialog(
      title: Text(
        existing == null
            ? 'Add recurring schedule'
            : 'Edit recurring schedule',
      ),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<int>(
                initialValue: _day,
                decoration: const InputDecoration(labelText: 'Day of week'),
                items: List.generate(
                  7,
                  (i) => DropdownMenuItem(
                    value: i + 1,
                    child: Text(_weekdayNames[i]),
                  ),
                ),
                onChanged: (v) => setState(() => _day = v ?? 1),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _start,
                decoration:
                    const InputDecoration(labelText: 'Start time (HH:mm)'),
                validator: _validateTimeText,
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _end,
                decoration:
                    const InputDecoration(labelText: 'End time (HH:mm)'),
                validator: _validateTimeText,
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: const [15, 20, 30, 45, 60].contains(_slotMinutes)
                    ? _slotMinutes
                    : 20,
                decoration: const InputDecoration(
                  labelText: 'Server schedule slot duration',
                ),
                items: const [15, 20, 30, 45, 60]
                    .map(
                      (v) => DropdownMenuItem(
                        value: v,
                        child: Text('$v minutes'),
                      ),
                    )
                    .toList(),
                onChanged: (v) => setState(() => _slotMinutes = v ?? 20),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _effectiveFrom,
                decoration: const InputDecoration(
                  labelText: 'Effective from (YYYY-MM-DD)',
                ),
                validator: (v) =>
                    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v?.trim() ?? '')
                        ? null
                        : 'Enter YYYY-MM-DD',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState?.validate() ?? false) {
              Navigator.pop(context, <String, dynamic>{
                'dayOfWeek': _day,
                'startTime': _start.text.trim(),
                'endTime': _end.text.trim(),
                'slotMinutes': _slotMinutes,
                'effectiveFrom': _effectiveFrom.text.trim(),
                'effectiveUntil': existing?['effectiveUntil'],
                'active': existing?['active'] ?? true,
              });
            }
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _ExceptionEditorDialog extends StatefulWidget {
  const _ExceptionEditorDialog({required this.defaultDate});

  final String defaultDate;

  @override
  State<_ExceptionEditorDialog> createState() => _ExceptionEditorDialogState();
}

class _ExceptionEditorDialogState extends State<_ExceptionEditorDialog> {
  final _form = GlobalKey<FormState>();
  String _type = 'LEAVE';
  late final TextEditingController _dateController;
  final TextEditingController _startController = TextEditingController();
  final TextEditingController _endController = TextEditingController();
  final TextEditingController _reasonController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _dateController = TextEditingController(text: widget.defaultDate);
  }

  @override
  void dispose() {
    _dateController.dispose();
    _startController.dispose();
    _endController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add schedule exception'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _type,
                decoration: const InputDecoration(labelText: 'Type'),
                items: const ['LEAVE', 'BLOCKED']
                    .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                    .toList(),
                onChanged: (v) => setState(() => _type = v ?? 'LEAVE'),
              ),
              TextFormField(
                controller: _dateController,
                decoration:
                    const InputDecoration(labelText: 'Date (YYYY-MM-DD)'),
                validator: (v) =>
                    RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v?.trim() ?? '')
                        ? null
                        : 'Enter YYYY-MM-DD',
              ),
              TextFormField(
                controller: _startController,
                decoration: const InputDecoration(
                  labelText: 'Start time (HH:mm, optional for full-day LEAVE)',
                ),
              ),
              TextFormField(
                controller: _endController,
                decoration: const InputDecoration(
                  labelText: 'End time (HH:mm, optional for full-day LEAVE)',
                ),
              ),
              TextFormField(
                controller: _reasonController,
                decoration: const InputDecoration(labelText: 'Reason'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (_form.currentState?.validate() ?? false) {
              Navigator.pop(context, <String, dynamic>{
                'date': _dateController.text.trim(),
                'type': _type,
                'startTime': _startController.text.trim().isEmpty
                    ? null
                    : _startController.text.trim(),
                'endTime': _endController.text.trim().isEmpty
                    ? null
                    : _endController.text.trim(),
                'reason': _reasonController.text.trim(),
                'active': true,
              });
            }
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
