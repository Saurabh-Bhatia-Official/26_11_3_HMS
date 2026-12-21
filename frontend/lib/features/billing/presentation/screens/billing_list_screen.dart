import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gap/gap.dart';
import 'package:go_router/go_router.dart';
import 'package:hospital_management/core/auth/session_service.dart';
import 'package:hospital_management/core/providers/hms_providers.dart';
import 'package:hospital_management/core/providers/tenant_context_provider.dart';
import 'package:hospital_management/core/utils/advance_payment_validator.dart';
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
    // Keep the autoDispose patientListProvider subscribed for the duration of
    // the await; otherwise Riverpod disposes it mid-sync/query and throws
    // "disposed during loading state, yet no value could be emitted".
    for (var attempt = 0; attempt < 2; attempt++) {
      final subscription = ref.listenManual(patientListProvider, (_, __) {});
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
      } finally {
        subscription.close();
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
    int amountPaise = 50000;
    String paymentMode = 'Cash';
    final amountController = TextEditingController(text: '500');
    final formKey = GlobalKey<FormState>();
    final invoiceUuid = const Uuid().v4();
    final paymentKey = const Uuid().v4();
    var isSubmitting = false;
    String? dialogError;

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
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setModalState) {
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.receipt_long, color: Colors.teal),
                Gap(8),
                Flexible(child: Text('Generate Instant OPD Receipt')),
              ],
            ),
            content: SizedBox(
              width: 480,
              child: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (dialogError != null) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Text(
                            dialogError!,
                            style: TextStyle(
                              color: Colors.red.shade800,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        const Gap(12),
                      ],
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
                            contentPadding: EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                          ),
                          items: uniquePatients.values.map((p) {
                            return DropdownMenuItem<String>(
                              value: p.uhid as String,
                              child: Text(
                                  '${p.name} (${p.uhid}) - ${p.phone ?? ""}'),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null &&
                                uniquePatients.containsKey(val)) {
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
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Custom Total Amount (₹)',
                          prefixIcon: Icon(Icons.currency_rupee),
                          border: OutlineInputBorder(),
                        ),
                        validator: (v) {
                          final parsed =
                              AdvancePaymentValidator.parseRupeesToPaise(
                                  v ?? '');
                          if (parsed == null || parsed <= 0) {
                            return 'Enter a valid amount greater than ₹0';
                          }
                          return null;
                        },
                        onChanged: (v) {
                          final parsed =
                              AdvancePaymentValidator.parseRupeesToPaise(v);
                          setModalState(() {
                            amountPaise = parsed ?? 0;
                            dialogError = null;
                          });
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
            ),
            actions: [
              TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              FilledButton.icon(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        if (!(formKey.currentState?.validate() ?? false)) {
                          return;
                        }
                        final parsedPaise =
                            AdvancePaymentValidator.parseRupeesToPaise(
                                amountController.text);
                        if (parsedPaise == null || parsedPaise <= 0) {
                          setModalState(() {
                            dialogError =
                                'Enter a valid amount greater than ₹0.';
                          });
                          return;
                        }
                        amountPaise = parsedPaise;
                        final hospitalKey =
                            TenantScope.requireScopedHospitalKey(
                                ref.read(activeHospitalKeyProvider));
                        final guard = TenantRequestGuard(hospitalKey);
                        final timeStr =
                            'Today, ${TimeOfDay.now().format(context)}';
                        setModalState(() {
                          isSubmitting = true;
                          dialogError = null;
                        });
                        try {
                          final db = ref.read(appDatabaseProvider);
                          String invoiceNo;
                          var paymentRecorded = true;
                          String? paymentError;

                          var savedOffline = false;
                          if (remoteSession) {
                            final patientUuid = selectedPatientUuid;
                            if (patientUuid == null || patientUuid.isEmpty) {
                              throw const BackendApiException(
                                'Select a registered patient before creating an invoice.',
                              );
                            }

                            final backendApi =
                                ref.read(backendApiClientProvider);
                            final reachable =
                                await backendApi.isBackendReachable();
                            if (!guard.isStillActive(
                              ref.read(activeHospitalKeyProvider),
                            )) {
                              return;
                            }

                            int? serverPatientId;
                            if (reachable) {
                              final syncResult = await ref
                                  .read(patientSyncCoordinatorProvider)
                                  .synchronize();
                              if (!guard.isStillActive(
                                ref.read(activeHospitalKeyProvider),
                              )) {
                                return;
                              }
                              serverPatientId =
                                  await db.patientSyncDao.serverPatientId(
                                patientUuid,
                                hospitalKey: hospitalKey,
                              );
                              if (!guard.isStillActive(
                                ref.read(activeHospitalKeyProvider),
                              )) {
                                return;
                              }
                              if (serverPatientId == null ||
                                  serverPatientId <= 0) {
                                final syncState =
                                    await db.patientSyncDao.syncState(
                                  patientUuid,
                                  hospitalKey: hospitalKey,
                                );
                                if (!guard.isStillActive(
                                  ref.read(activeHospitalKeyProvider),
                                )) {
                                  return;
                                }
                                if (syncState == 'CONFLICT' ||
                                    syncState == 'BLOCKED_AUTH' ||
                                    (syncResult.blocked &&
                                        !syncResult.networkUnavailable)) {
                                  final syncDetail = syncResult.error ??
                                      (syncState == 'CONFLICT'
                                          ? 'The patient has a synchronization conflict that must be resolved.'
                                          : 'The active hospital session does not allow patient synchronization.');
                                  throw BackendApiException(
                                    'Could not synchronize $selectedPatientName. $syncDetail',
                                  );
                                }
                              }
                            } else {
                              serverPatientId =
                                  await db.patientSyncDao.serverPatientId(
                                patientUuid,
                                hospitalKey: hospitalKey,
                              );
                            }

                            if (!reachable ||
                                serverPatientId == null ||
                                serverPatientId <= 0) {
                              // Offline-first fallback: preserve the receipt locally
                              // and queue it to sync after the patient reconciles.
                              invoiceNo =
                                  'INV-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
                              final invoice = InvoiceModel(
                                id: 0,
                                uuid: invoiceUuid,
                                patientUuid: patientUuid,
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
                                enqueueSync: true,
                              );
                              savedOffline = true;
                            } else {
                              final invoiceType = switch (billType) {
                                'Lab Investigation' => 'lab',
                                'Pharmacy Dispensing' => 'pharmacy',
                                'IPD Interim Bill' => 'ipd',
                                _ => 'opd',
                              };

                              try {
                                final created = await backendApi.post(
                                  '/api/billing/invoices',
                                  body: {
                                    'uuid': invoiceUuid,
                                    'patientId': serverPatientId,
                                    'patientName': selectedPatientName,
                                    'uhid': selectedUhid,
                                    'invoiceType': invoiceType,
                                    'discountPaise': 0,
                                    'items': [
                                      {
                                        'itemType': invoiceType == 'lab'
                                            ? 'lab'
                                            : invoiceType == 'pharmacy'
                                                ? 'medicine'
                                                : 'service',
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
                                final createdInvoice =
                                    Map<String, dynamic>.from(created);
                                final backendInvoiceId =
                                    (createdInvoice['id'] as num?)?.toInt();
                                invoiceNo =
                                    createdInvoice['invoiceNo']?.toString() ??
                                        '';
                                if (backendInvoiceId == null ||
                                    backendInvoiceId <= 0 ||
                                    invoiceNo.isEmpty) {
                                  throw const BackendApiException(
                                    'The billing server did not return a valid invoice reference.',
                                  );
                                }

                                // Invoice creation and payment are separate backend operations.
                                // Reuse stable idempotencyKey so retries cannot double-charge.
                                if (amountPaise > 0) {
                                  try {
                                    await backendApi.post(
                                      '/api/billing/invoices/$backendInvoiceId/payments',
                                      idempotencyKey: paymentKey,
                                      body: {
                                        'paymentMode':
                                            paymentMode.toLowerCase(),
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
                                  } catch (err) {
                                    paymentRecorded = false;
                                    paymentError = err.toString();
                                  }
                                }

                                // Mirror the canonical server invoice locally immediately.
                                await db.hmsDao.insertInvoice(
                                  InvoiceModel(
                                    id: 0,
                                    serverId: backendInvoiceId,
                                    uuid: createdInvoice['uuid']?.toString() ??
                                        invoiceUuid,
                                    patientUuid: patientUuid,
                                    invoiceNo: invoiceNo,
                                    patientName: selectedPatientName,
                                    uhid: selectedUhid,
                                    billType: billType,
                                    subtotalPaise: amountPaise,
                                    taxPaise: 0,
                                    totalPaise: amountPaise,
                                    paidPaise:
                                        paymentRecorded ? amountPaise : 0,
                                    duePaise: paymentRecorded ? 0 : amountPaise,
                                    paymentMode: paymentMode,
                                    status: paymentRecorded ? 'Paid' : 'Issued',
                                    dateTime: timeStr,
                                    items: [
                                      {
                                        'description': '$billType Fee',
                                        'quantity': 1,
                                        'ratePaise': amountPaise,
                                        'amountPaise': amountPaise,
                                      }
                                    ],
                                  ),
                                  hospitalKey: hospitalKey,
                                  enqueueSync: false,
                                );
                              } on BackendConnectionException {
                                invoiceNo =
                                    'INV-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
                                final invoice = InvoiceModel(
                                  id: 0,
                                  uuid: invoiceUuid,
                                  patientUuid: patientUuid,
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
                                  enqueueSync: true,
                                );
                                savedOffline = true;
                              }
                            }
                          } else {
                            invoiceNo =
                                'INV-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';

                            final invoice = InvoiceModel(
                              id: 0,
                              uuid: invoiceUuid,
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

                          if (!guard.isStillActive(
                              ref.read(activeHospitalKeyProvider))) {
                            return;
                          }
                          ref.invalidate(invoicesListProvider);
                          ref.invalidate(dashboardStatsProvider);

                          if (ctx.mounted) {
                            Navigator.pop(ctx);
                          }
                          if (mounted) {
                            final msg = savedOffline
                                ? 'Receipt $invoiceNo saved locally for $selectedPatientName (pending sync).'
                                : paymentRecorded
                                    ? 'Receipt $invoiceNo created for $selectedPatientName!'
                                    : 'Invoice $invoiceNo created, but payment failed${paymentError != null ? ': $paymentError' : ''}. It remains due.';
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                content: Text(msg),
                                backgroundColor: savedOffline
                                    ? Colors.orange.shade800
                                    : paymentRecorded
                                        ? Colors.teal.shade800
                                        : Colors.orange.shade800,
                                action: SnackBarAction(
                                  label: 'View',
                                  textColor: Colors.white,
                                  onPressed: () =>
                                      this.context.go('/billing/$invoiceNo'),
                                ),
                              ),
                            );
                          }
                        } catch (error) {
                          if (ctx.mounted) {
                            setModalState(() {
                              isSubmitting = false;
                              dialogError = 'Could not create receipt: $error';
                            });
                          }
                        }
                      },
                icon: isSubmitting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check, size: 18),
                label: Text(
                  isSubmitting ? 'Saving...' : 'Create & Save Receipt',
                ),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() {
      Future<void>.delayed(
        const Duration(milliseconds: 350),
        amountController.dispose,
      );
    });
  }

  bool _matchesBillTypeFilter(String billType, String filterType) {
    if (filterType == 'All Invoices') return true;
    final actual = billType.trim().toLowerCase();
    return switch (filterType) {
      'OPD Consultation' => actual == 'opd consultation' || actual == 'opd',
      'Lab Investigation' => actual == 'lab investigation' ||
          actual == 'lab' ||
          actual == 'laboratory',
      'Pharmacy Dispensing' =>
        actual == 'pharmacy dispensing' || actual == 'pharmacy',
      'IPD Interim Bill' => actual == 'ipd interim bill' || actual == 'ipd',
      _ => billType == filterType,
    };
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final invoicesAsync = ref.watch(invoicesListProvider);

    final isCompactBar = MediaQuery.sizeOf(context).width < 680;
    return Scaffold(
      backgroundColor: colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text(
          'Billing, Invoices & Revenue',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: isCompactBar
            ? [
                IconButton(
                  tooltip: 'Refresh invoices',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => ref.invalidate(invoicesListProvider),
                ),
                IconButton(
                  tooltip: 'New OPD Receipt',
                  icon: const Icon(Icons.receipt_long),
                  onPressed: _showQuickInvoiceDialog,
                ),
              ]
            : [
                IconButton(
                  tooltip: 'Refresh invoices',
                  icon: const Icon(Icons.refresh),
                  onPressed: () => ref.invalidate(invoicesListProvider),
                ),
                const Gap(4),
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
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.receipt_outlined),
                        const Gap(8),
                        const Text('Type: ',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                        DropdownButton<String>(
                          value: const [
                            'All Invoices',
                            'OPD Consultation',
                            'Lab Investigation',
                            'Pharmacy Dispensing',
                            'IPD Interim Bill',
                          ].contains(_filterType)
                              ? _filterType
                              : 'All Invoices',
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                                value: 'All Invoices',
                                child: Text('All Invoices')),
                            DropdownMenuItem(
                                value: 'OPD Consultation',
                                child: Text('OPD Consultations')),
                            DropdownMenuItem(
                                value: 'Lab Investigation',
                                child: Text('Lab Investigations')),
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
                      ],
                    ),
                    invoicesAsync.when(
                      data: (list) {
                        final visible = list
                            .where((i) =>
                                _matchesBillTypeFilter(i.billType, _filterType))
                            .toList();
                        final totalCollectedPaise =
                            visible.fold<int>(0, (sum, i) => sum + i.paidPaise);
                        final totalDuePaise =
                            visible.fold<int>(0, (sum, i) => sum + i.duePaise);
                        return Wrap(
                          spacing: 16,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              'Invoices: ${visible.length}',
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                            Text(
                              'Total Collected: ${AdvancePaymentValidator.formatRupees(totalCollectedPaise)}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green),
                            ),
                            if (totalDuePaise > 0)
                              Text(
                                'Pending Due: ${AdvancePaymentValidator.formatRupees(totalDuePaise)}',
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: Colors.red.shade700,
                                ),
                              ),
                          ],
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
                  final filtered = invoices
                      .where((i) =>
                          _matchesBillTypeFilter(i.billType, _filterType))
                      .toList();

                  if (filtered.isEmpty) {
                    return const Center(child: Text('No invoices recorded.'));
                  }

                  return ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const Gap(10),
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      return Card(
                        elevation: 0,
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: colorScheme.outlineVariant),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final isNarrow = constraints.maxWidth < 700;
                              final infoSection = Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  CircleAvatar(
                                    radius: 20,
                                    backgroundColor:
                                        colorScheme.primaryContainer,
                                    child: Icon(
                                      Icons.receipt_long_rounded,
                                      size: 20,
                                      color: colorScheme.onPrimaryContainer,
                                    ),
                                  ),
                                  const Gap(12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              item.invoiceNo,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 15,
                                              ),
                                            ),
                                            StatusChip(label: item.status),
                                          ],
                                        ),
                                        const Gap(4),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 2,
                                          crossAxisAlignment:
                                              WrapCrossAlignment.center,
                                          children: [
                                            Text(
                                              item.patientName,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w600,
                                                fontSize: 14,
                                              ),
                                            ),
                                            if (item.uhid.isNotEmpty)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 1),
                                                decoration: BoxDecoration(
                                                  color: colorScheme
                                                      .surfaceContainerHighest,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: Text(
                                                  item.uhid,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        const Gap(6),
                                        Wrap(
                                          spacing: 12,
                                          runSpacing: 4,
                                          children: [
                                            Text(
                                              'Category: ${item.billType}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                            Text(
                                              'Mode: ${item.paymentMode}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                            Text(
                                              item.dateTime,
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              );

                              final amountAndActions = Wrap(
                                alignment: isNarrow
                                    ? WrapAlignment.spaceBetween
                                    : WrapAlignment.end,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  Column(
                                    crossAxisAlignment: isNarrow
                                        ? CrossAxisAlignment.start
                                        : CrossAxisAlignment.end,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        item.totalFormatted,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 16,
                                        ),
                                      ),
                                      if (item.duePaise > 0)
                                        Text(
                                          'Due: ${item.dueFormatted}',
                                          style: TextStyle(
                                            color: Colors.red.shade700,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                          ),
                                        )
                                      else
                                        Text(
                                          'Settled',
                                          style: TextStyle(
                                            color: Colors.green.shade700,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                          ),
                                        ),
                                    ],
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (item.status != 'Paid')
                                        OutlinedButton.icon(
                                          icon:
                                              const Icon(Icons.check, size: 14),
                                          label: const Text('Mark Paid'),
                                          onPressed: () => _markAsPaid(item),
                                        ),
                                      FilledButton.tonal(
                                        onPressed: () => context.go(
                                          '/billing/${item.id > 0 ? item.id : item.invoiceNo}',
                                        ),
                                        child: const Text('View Bill'),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline,
                                            color: Colors.red, size: 20),
                                        tooltip: 'Void / Delete Invoice',
                                        onPressed: () =>
                                            _confirmDeleteInvoice(item),
                                      ),
                                    ],
                                  ),
                                ],
                              );

                              if (isNarrow) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    infoSection,
                                    const Divider(height: 18),
                                    amountAndActions,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(child: infoSection),
                                  const Gap(16),
                                  amountAndActions,
                                ],
                              );
                            },
                          ),
                        ),
                      );
                    },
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
