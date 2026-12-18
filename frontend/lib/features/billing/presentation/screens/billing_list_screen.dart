import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/widgets/status_chip.dart';
import 'package:hospital_management/data/database/app_database.dart';
import 'package:hospital_management/data/models/billing_models.dart';
import 'package:hospital_management/data/remote/backend_api_client.dart';
import 'package:hospital_management/data/remote/hms_sync_service.dart';
import 'package:uuid/uuid.dart';

class BillingListScreen extends ConsumerStatefulWidget {
  const BillingListScreen({super.key});

  @override
  ConsumerState<BillingListScreen> createState() => _BillingListScreenState();
}

class _BillingListScreenState extends ConsumerState<BillingListScreen> {
  String _filterType = 'All Invoices';

  @override
  void initState() {
    super.initState();
    ref.listenManual<String?>(activeHospitalKeyProvider, (previous, next) {
      if (previous != next && mounted) {
        setState(() => _filterType = 'All Invoices');
      }
    });
  }

  Future<void> _markAsPaid(InvoiceModel item) async {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    final db = ref.read(appDatabaseProvider);
    await db.hmsDao.updateInvoiceStatus(
      item.invoiceNo,
      'Paid',
      item.totalPaise,
      paymentMode: item.paymentMode.isNotEmpty ? item.paymentMode : 'Cash',
      hospitalKey: hospitalKey,
    );
    if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    if ((ref.read(sessionProvider).user?.isHospitalScopedRemote ?? false) &&
        !hospitalKey.startsWith('local_id:')) {
      await ref.read(hmsSyncServiceProvider).syncPending();
      if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) return;
    }
    ref.invalidate(invoicesListProvider);
    ref.invalidate(dashboardStatsProvider);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Invoice ${item.invoiceNo} marked as Paid & Settled.'),
          backgroundColor: Colors.teal.shade800,
        ),
      );
    }
  }

  void _confirmDeleteInvoice(InvoiceModel item) {
    final hospitalKey = TenantScope.requireScopedHospitalKey(
        ref.read(activeHospitalKeyProvider));
    final guard = TenantRequestGuard(hospitalKey);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Void / Delete ${item.invoiceNo}?'),
        content: Text(
          'Are you sure you want to void and delete invoice ${item.invoiceNo} for ${item.patientName} (Total: ${item.totalFormatted})?\n\nThis will remove it from accounts ledger.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () async {
              Navigator.pop(ctx);
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              final db = ref.read(appDatabaseProvider);
              await db.hmsDao.deleteInvoice(
                item.id,
                item.invoiceNo,
                hospitalKey: hospitalKey,
              );
              if (!guard.isStillActive(ref.read(activeHospitalKeyProvider))) {
                return;
              }
              ref.invalidate(invoicesListProvider);
              ref.invalidate(dashboardStatsProvider);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content:
                        Text('Invoice ${item.invoiceNo} voided and removed.'),
                    backgroundColor: Colors.red.shade800,
                  ),
                );
              }
            },
            child: const Text('Delete Invoice'),
          ),
        ],
      ),
    );
  }

  /// Loads patients for the currently active hospital. A tenant switch can
  /// invalidate an in-flight auto-dispose patient-list request; retry once
  /// against the new active tenant rather than showing a transient stale-result
  /// error to the user. The patient provider's tenant guards remain in place.
  Future<List<dynamic>> _loadPatientsForInvoice() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await ref.read(patientListProvider.future);
      } catch (error) {
        final isStalePatientResult = error is TenantContextException &&
            error.message.toLowerCase().contains('stale patient list');
        final currentHospitalKey = ref.read(activeHospitalKeyProvider);

        if (attempt == 0 &&
            isStalePatientResult &&
            TenantScope.isScopedHospitalKey(currentHospitalKey)) {
          ref.invalidate(patientListProvider);
          continue;
        }
        rethrow;
      }
    }

    throw const TenantContextException(
      'Could not load patients for the active hospital. Please try again.',
    );
  }

  Future<void> _showQuickInvoiceDialog() async {
    final remoteSession = ref.read(sessionProvider).user?.isRemote == true;
    // Wait for the patient provider so a still-loading list is not mistaken
    // for an empty hospital and silently converted into a walk-in receipt.
    List<dynamic> patients;
    try {
      patients = await _loadPatientsForInvoice();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load patients: $error')),
        );
      }
      return;
    }
    if (!mounted) return;
    final uniquePatients = <String, dynamic>{};
    for (final p in patients) {
      if (p.uhid.isNotEmpty) uniquePatients[p.uhid] = p;
    }

    String selectedPatientName = uniquePatients.isNotEmpty
        ? (uniquePatients.values.first.name as String)
        : 'Walk-in Patient';
    String selectedUhid =
        uniquePatients.isNotEmpty ? uniquePatients.keys.first : 'WALK-IN';
    String? selectedPatientUuid = uniquePatients.isNotEmpty
        ? (uniquePatients.values.first.uuid as String)
        : null;
    String billType = 'OPD Consultation';
    int amountPaise = 0;
    String paymentMode = 'Cash';
    final amountController = TextEditingController();

    if (remoteSession && uniquePatients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Register and synchronize a patient before creating a remote invoice.',
          ),
        ),
      );
      amountController.dispose();
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.receipt_long, color: Colors.teal),
                Gap(8),
                Text('Generate Instant OPD Receipt'),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Select Patient',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const Gap(8),
                    if (uniquePatients.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: uniquePatients.containsKey(selectedUhid)
                            ? selectedUhid
                            : uniquePatients.keys.first,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                          contentPadding:
                              EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        items: uniquePatients.values.map((p) {
                          return DropdownMenuItem<String>(
                            value: p.uhid as String,
                            child: Text(
                                '${p.name} (${p.uhid}) - ${p.phone ?? ""}'),
                          );
                        }).toList(),
                        onChanged: (val) {
                          if (val != null && uniquePatients.containsKey(val)) {
                            final match = uniquePatients[val]!;
                            setModalState(() {
                              selectedUhid = match.uhid;
                              selectedPatientName = match.name;
                              selectedPatientUuid = match.uuid as String;
                            });
                          }
                        },
                      )
                    else
                      TextFormField(
                        initialValue: selectedPatientName,
                        decoration: const InputDecoration(
                          labelText: 'Patient Name',
                          prefixIcon: Icon(Icons.person_outline),
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (v) => selectedPatientName = v,
                      ),
                    const Gap(16),
                    const Text('Bill Type / Category',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const Gap(8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        'OPD Consultation',
                        'Specialist Review',
                        'Emergency Triage',
                        'Pharmacy Dispensing',
                        'Lab Investigation',
                      ].map((type) {
                        return ChoiceChip(
                          label: Text(type),
                          selected: billType == type,
                          onSelected: (selected) {
                            if (selected) {
                              setModalState(() {
                                billType = type;
                                if (type == 'OPD Consultation') {
                                  amountPaise = 50000;
                                  amountController.text = '500';
                                } else if (type == 'Specialist Review') {
                                  amountPaise = 80000;
                                  amountController.text = '800';
                                } else if (type == 'Emergency Triage') {
                                  amountPaise = 150000;
                                  amountController.text = '1500';
                                } else if (type == 'Lab Investigation') {
                                  amountPaise = 65000;
                                  amountController.text = '650';
                                } else if (type == 'Pharmacy Dispensing') {
                                  amountPaise = 32000;
                                  amountController.text = '320';
                                }
                              });
                            }
                          },
                        );
                      }).toList(),
                    ),
                    const Gap(16),
                    const Text('Amount (₹)',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const Gap(8),
                    Wrap(
                      spacing: 8,
                      children: [300, 500, 800, 1500].map((amt) {
                        return ActionChip(
                          label: Text('₹$amt'),
                          onPressed: () {
                            setModalState(() {
                              amountPaise = amt * 100;
                              amountController.text = amt.toString();
                            });
                          },
                        );
                      }).toList(),
                    ),
                    const Gap(8),
                    TextFormField(
                      controller: amountController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Custom Total Amount (₹)',
                        prefixIcon: Icon(Icons.currency_rupee),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (v) {
                        final val = int.tryParse(v) ?? 0;
                        amountPaise = val * 100;
                      },
                    ),
                    const Gap(16),
                    const Text('Payment Mode',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    const Gap(8),
                    Wrap(
                      spacing: 8,
                      children: ['Cash', 'UPI', 'Card'].map((mode) {
                        return ChoiceChip(
                          avatar: Icon(
                            mode == 'Cash'
                                ? Icons.money
                                : mode == 'UPI'
                                    ? Icons.qr_code
                                    : Icons.credit_card,
                            size: 16,
                          ),
                          label: Text(mode),
                          selected: paymentMode == mode,
                          onSelected: (selected) {
                            if (selected) {
                              setModalState(() => paymentMode = mode);
                            }
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              FilledButton.icon(
                onPressed: () async {
                  final hospitalKey = TenantScope.requireScopedHospitalKey(
                      ref.read(activeHospitalKeyProvider));
                  final guard = TenantRequestGuard(hospitalKey);
                  Navigator.pop(ctx);
                  try {
                    final db = ref.read(appDatabaseProvider);
                    String invoiceNo;
                    var paymentRecorded = true;

                    if (remoteSession) {
                      final patientUuid = selectedPatientUuid;
                      if (patientUuid == null || patientUuid.isEmpty) {
                        throw const BackendApiException(
                          'Select a registered patient before creating an invoice.',
                        );
                      }

                      // A locally registered patient may still be waiting in the
                      // durable patient outbox. Drain that outbox before asking the
                      // billing API to create an invoice. The coordinator validates
                      // the authenticated hospital session and only acknowledges a
                      // patient after the same hospital confirms the server record.
                      final syncResult = await ref
                          .read(patientSyncCoordinatorProvider)
                          .synchronize();
                      if (!guard.isStillActive(
                        ref.read(activeHospitalKeyProvider),
                      )) {
                        return;
                      }

                      final serverPatientId =
                          await db.patientSyncDao.serverPatientId(
                        patientUuid,
                        hospitalKey: hospitalKey,
                      );
                      if (!guard.isStillActive(
                        ref.read(activeHospitalKeyProvider),
                      )) {
                        return;
                      }
                      if (serverPatientId == null || serverPatientId <= 0) {
                        final syncState = await db.patientSyncDao.syncState(
                          patientUuid,
                          hospitalKey: hospitalKey,
                        );
                        if (!guard.isStillActive(
                          ref.read(activeHospitalKeyProvider),
                        )) {
                          return;
                        }
                        final syncDetail = syncResult.error ??
                            (syncResult.blocked
                                ? 'The active hospital session does not allow patient synchronization.'
                                : syncState == 'CONFLICT'
                                    ? 'The patient has a synchronization conflict that must be resolved.'
                                    : 'The patient is still pending synchronization.');
                        throw BackendApiException(
                          'Could not synchronize $selectedPatientName. $syncDetail',
                        );
                      }

                      final invoiceType = switch (billType) {
                        'Lab Investigation' => 'lab',
                        'Pharmacy Dispensing' => 'pharmacy',
                        _ => 'opd',
                      };

                      final created =
                          await ref.read(backendApiClientProvider).post(
                        '/api/billing/invoices',
                        body: {
                          'patientId': serverPatientId,
                          'patientName': selectedPatientName,
                          'uhid': selectedUhid,
                          'invoiceType': invoiceType,
                          'discountPaise': 0,
                          'items': [
                            {
                              'itemType': 'service',
                              'itemId': null,
                              'description': '$billType Fee',
                              'qty': 1,
                              'unitPricePaise': amountPaise,
                              'discountPaise': 0,
                              'taxRatePct': 0,
                            },
                          ],
                        },
                      );

                      if (!guard.isStillActive(
                        ref.read(activeHospitalKeyProvider),
                      )) {
                        return;
                      }
                      if (created is! Map) {
                        throw const BackendApiException(
                          'The billing server returned an invalid invoice response.',
                        );
                      }
                      final createdInvoice = Map<String, dynamic>.from(created);
                      final backendInvoiceId =
                          (createdInvoice['id'] as num?)?.toInt();
                      invoiceNo = createdInvoice['invoiceNo']?.toString() ?? '';
                      if (backendInvoiceId == null ||
                          backendInvoiceId <= 0 ||
                          invoiceNo.isEmpty) {
                        throw const BackendApiException(
                          'The billing server did not return a valid invoice reference.',
                        );
                      }

                      // Invoice creation and payment are separate backend operations.
                      // If payment fails, retain the invoice and report it as unpaid.
                      if (amountPaise > 0) {
                        final paymentKey = const Uuid().v4();
                        try {
                          await ref.read(backendApiClientProvider).post(
                            '/api/billing/invoices/$backendInvoiceId/payments',
                            idempotencyKey: paymentKey,
                            body: {
                              'paymentMode': paymentMode,
                              'amountPaise': amountPaise,
                              'referenceNo': null,
                              'idempotencyKey': paymentKey,
                            },
                          );
                          if (!guard.isStillActive(
                            ref.read(activeHospitalKeyProvider),
                          )) {
                            return;
                          }
                        } catch (_) {
                          paymentRecorded = false;
                        }
                      }
                    } else {
                      final timeStr =
                          'Today, ${TimeOfDay.now().format(context)}';
                      invoiceNo =
                          'INV-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';

                      final invoice = InvoiceModel(
                        id: 0,
                        uuid: const Uuid().v4(),
                        patientUuid: selectedPatientUuid ?? '',
                        invoiceNo: invoiceNo,
                        patientName: selectedPatientName,
                        uhid: selectedUhid,
                        billType: billType,
                        subtotalPaise: amountPaise,
                        taxPaise: 0,
                        totalPaise: amountPaise,
                        paidPaise: amountPaise,
                        duePaise: 0,
                        paymentMode: paymentMode,
                        status: 'Paid',
                        dateTime: timeStr,
                        items: [
                          {
                            'description': '$billType Fee',
                            'quantity': 1,
                            'ratePaise': amountPaise,
                            'amountPaise': amountPaise,
                          }
                        ],
                      );

                      await db.hmsDao.insertInvoice(
                        invoice,
                        hospitalKey: hospitalKey,
                      );
                    }

                    if (!guard
                        .isStillActive(ref.read(activeHospitalKeyProvider))) {
                      return;
                    }
                    ref.invalidate(invoicesListProvider);
                    ref.invalidate(dashboardStatsProvider);

                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(paymentRecorded
                              ? 'Receipt $invoiceNo created for $selectedPatientName!'
                              : 'Invoice $invoiceNo created, but payment was not recorded. It remains due.'),
                          backgroundColor: paymentRecorded
                              ? Colors.teal.shade800
                              : Colors.orange.shade800,
                          action: SnackBarAction(
                            label: 'View',
                            textColor: Colors.white,
                            onPressed: () => context.go('/billing/$invoiceNo'),
                          ),
                        ),
                      );
                    }
                  } catch (error) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Could not create receipt: $error'),
                          backgroundColor: Theme.of(context).colorScheme.error,
                        ),
                      );
                    }
                  }
                },
                icon: const Icon(Icons.check, size: 18),
                label: const Text('Create & Save Receipt'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(amountController.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final invoicesAsync = ref.watch(invoicesListProvider);

    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('Billing, Invoices & Revenue'),
        actions: [
          FilledButton.icon(
            onPressed: _showQuickInvoiceDialog,
            icon: const Icon(Icons.receipt_long, size: 18),
            label: const Text('New OPD Receipt'),
          ),
          const Gap(16),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    const Icon(Icons.receipt_outlined),
                    const Gap(8),
                    const Text('Type: ',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    DropdownButton<String>(
                      value: const [
                        'All Invoices',
                        'OPD Consultation',
                        'Pharmacy Dispensing',
                        'IPD Interim Bill',
                      ].contains(_filterType)
                          ? _filterType
                          : 'All Invoices',
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(
                            value: 'All Invoices', child: Text('All Invoices')),
                        DropdownMenuItem(
                            value: 'OPD Consultation',
                            child: Text('OPD Consultations')),
                        DropdownMenuItem(
                            value: 'Pharmacy Dispensing',
                            child: Text('Pharmacy Dispensing')),
                        DropdownMenuItem(
                            value: 'IPD Interim Bill',
                            child: Text('IPD Interim Bills')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _filterType = v);
                      },
                    ),
                    const Spacer(),
                    invoicesAsync.when(
                      data: (list) {
                        final totalPaise =
                            list.fold<int>(0, (sum, i) => sum + i.paidPaise);
                        return Text(
                          'Total Collected: ₹${(totalPaise / 100).toStringAsFixed(2)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, color: Colors.green),
                        );
                      },
                      loading: () => const SizedBox.shrink(),
                      error: (_, __) => const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            ),
            const Gap(16),
            Expanded(
              child: invoicesAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) =>
                    Center(child: Text('Error loading invoices: $e')),
                data: (invoices) {
                  final filtered = _filterType == 'All Invoices'
                      ? invoices
                      : invoices
                          .where((i) => i.billType == _filterType)
                          .toList();

                  if (filtered.isEmpty) {
                    return const Center(child: Text('No invoices recorded.'));
                  }

                  return Card(
                    elevation: 1,
                    clipBehavior: Clip.antiAlias,
                    child: ListView.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final item = filtered[index];
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 12),
                          leading: CircleAvatar(
                            radius: 22,
                            backgroundColor: colorScheme.primaryContainer,
                            child: Icon(Icons.receipt,
                                color: colorScheme.onPrimaryContainer),
                          ),
                          title: Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(item.invoiceNo,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16)),
                              Text(item.patientName,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w600)),
                              Text(item.uhid,
                                  style: TextStyle(
                                      fontSize: 12,
                                      color: colorScheme.onSurfaceVariant)),
                              StatusChip(label: item.status),
                            ],
                          ),
                          subtitle: Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Type: ${item.billType} • Mode: ${item.paymentMode} • ${item.dateTime}',
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(item.totalFormatted,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16)),
                                  if (item.duePaise > 0)
                                    Text('Due: ${item.dueFormatted}',
                                        style: TextStyle(
                                            color: Colors.red.shade700,
                                            fontSize: 12))
                                  else
                                    Text('Settled',
                                        style: TextStyle(
                                            color: Colors.green.shade700,
                                            fontSize: 12)),
                                ],
                              ),
                              const Gap(12),
                              if (item.status != 'Paid') ...[
                                OutlinedButton.icon(
                                  icon: const Icon(Icons.check, size: 14),
                                  label: const Text('Mark Paid'),
                                  onPressed: () => _markAsPaid(item),
                                ),
                                const Gap(8),
                              ],
                              FilledButton.tonal(
                                onPressed: () =>
                                    context.go('/billing/${item.id}'),
                                child: const Text('View Bill'),
                              ),
                              const Gap(4),
                              IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    color: Colors.red, size: 20),
                                tooltip: 'Void / Delete Invoice',
                                onPressed: () => _confirmDeleteInvoice(item),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
