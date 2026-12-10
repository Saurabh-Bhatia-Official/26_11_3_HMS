import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gap/gap.dart';

/// Reusable healthcare-themed card displaying a hospital's public identity:
/// Hospital Name, 12-digit public Hospital ID (with Copy action), and Status.
/// Never displays internal UUIDs as public login identifiers.
class HospitalIdentityCard extends StatelessWidget {
  const HospitalIdentityCard({
    super.key,
    required this.hospitalName,
    required this.hospitalId,
    required this.status,
    this.subtitle,
    this.compact = false,
    this.onCopied,
  });

  final String hospitalName;
  final String? hospitalId;
  final String? status;
  final String? subtitle;
  final bool compact;
  final VoidCallback? onCopied;

  Future<void> _copyId(BuildContext context) async {
    final id = hospitalId?.trim() ?? '';
    if (id.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: id));
    onCopied?.call();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Hospital ID copied to clipboard.'),
        behavior: SnackBarBehavior.floating,
        duration: Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final idText = (hospitalId != null && hospitalId!.trim().isNotEmpty)
        ? hospitalId!.trim()
        : 'Pending Assignment';
    final canCopy = hospitalId != null && hospitalId!.trim().isNotEmpty;
    final statusLabel = (status != null && status!.trim().isNotEmpty)
        ? status!.trim().toUpperCase()
        : 'ACTIVE';
    final isApproved =
        statusLabel == 'APPROVED' || statusLabel == 'ACTIVE';

    return Container(
      padding: EdgeInsets.all(compact ? 14 : 18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.blue.shade50,
            Colors.white,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.blue.shade200),
      ),
      child: Wrap(
        spacing: 16,
        runSpacing: 12,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.shade700,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.local_hospital_rounded,
                  color: Colors.white,
                  size: 22,
                ),
              ),
              const Gap(12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            hospitalName,
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: Colors.blue.shade900,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Gap(8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: isApproved
                                ? Colors.green.shade50
                                : Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: isApproved
                                  ? Colors.green.shade300
                                  : Colors.orange.shade300,
                            ),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isApproved
                                  ? Colors.green.shade800
                                  : Colors.orange.shade800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const Gap(2),
                      Text(
                        subtitle!,
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.blue.shade200),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'HOSPITAL ID',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.8,
                        color: Colors.blue.shade700,
                      ),
                    ),
                    const Gap(2),
                    SelectableText(
                      idText,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: compact ? 15 : 17,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        color: Colors.blue.shade900,
                      ),
                    ),
                  ],
                ),
                if (canCopy) ...[
                  const Gap(10),
                  FilledButton.tonalIcon(
                    onPressed: () => _copyId(context),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy ID'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
