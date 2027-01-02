import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/snack_utils.dart';
import '../../data/models/models.dart';
import '../../state/app_controller.dart';

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Lists the statement uploads that still have drafts, to delete one of them.
Future<void> showDeleteUploadSheet(BuildContext context) async {
  final deleted = await showModalBottomSheet<int>(
    context: context,
    routeSettings: const RouteSettings(name: 'Delete Upload'),
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _DeleteUploadSheet(),
  );
  if (deleted != null && context.mounted) {
    showTopSnack(context, '${_drafts(deleted)} deleted');
  }
}

String _drafts(int count) => count == 1 ? '1 draft' : '$count drafts';

/// "15 Dec", with the year once it is half a year away and could be unclear.
String _day(DateTime d) {
  final day = '${d.day} ${_months[d.month - 1]}';
  return DateTime.now().difference(d).inDays > 180 ? '$day ${d.year}' : day;
}

/// "1 – 15 Dec", or "26 Nov – 3 Dec".
String _period(DraftUploadDto u) {
  final from = DateTime.parse(u.fromDate);
  final to = DateTime.parse(u.toDate);
  if (from == to) return _day(to);
  final sameMonth = from.year == to.year && from.month == to.month;
  return '${sameMonth ? from.day : _day(from)} – ${_day(to)}';
}

class _DeleteUploadSheet extends StatefulWidget {
  const _DeleteUploadSheet();

  @override
  State<_DeleteUploadSheet> createState() => _DeleteUploadSheetState();
}

class _DeleteUploadSheetState extends State<_DeleteUploadSheet> {
  /// null while loading.
  List<DraftUploadDto>? _uploads;
  bool _failed = false;
  String? _deletingId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final uploads = await context.read<AppController>().api.fetchDraftUploads();
      if (mounted) setState(() => _uploads = uploads);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  String _accountName(DraftUploadDto u) {
    for (final a in context.read<AppController>().accounts) {
      if (a.id == u.accountId) return a.name;
    }
    return 'Account';
  }

  Future<void> _delete(DraftUploadDto upload) async {
    final app = context.read<AppController>();
    final confirmed = await showDialog<bool>(
      context: context,
      routeSettings: const RouteSettings(name: 'Confirm Delete Upload'),
      builder: (_) => _ConfirmDialog(
        title: 'Delete ${_drafts(upload.count)}?',
        upload: '${_accountName(upload)} · ${_period(upload)}',
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deletingId = upload.id);

    final int deleted;
    try {
      deleted = await app.api.deleteDraftUpload(upload.id);
    } catch (_) {
      if (!mounted) return;
      showTopSnack(context, "Couldn't delete. Please try again.");
      setState(() => _deletingId = null);
      // It may have been settled or deleted somewhere else
      return _load();
    }
    try {
      await app.refreshAll();
    } catch (_) {
      // They are deleted; the lists catch up with the next reload.
    }
    if (mounted) Navigator.pop(context, deleted);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final uploads = _uploads;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 20, 0, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                'Delete an upload',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            if (uploads != null)
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: uploads.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 20, endIndent: 20),
                  itemBuilder: (_, i) => _UploadTile(
                    upload: uploads[i],
                    accountName: _accountName(uploads[i]),
                    deleting: uploads[i].id == _deletingId,
                    onTap: _deletingId == null
                        ? () => _delete(uploads[i])
                        : null,
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Center(
                  child: _failed
                      ? const Text("Couldn't load. Please try again.")
                      : const CircularProgressIndicator(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _UploadTile extends StatelessWidget {
  const _UploadTile({
    required this.upload,
    required this.accountName,
    required this.deleting,
    required this.onTap,
  });

  final DraftUploadDto upload;
  final String accountName;
  final bool deleting;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final uploadedAt = DateTime.parse(upload.uploadedAt).toLocal();
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          accountName,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(' · ${_drafts(upload.count)}',
                          style: theme.textTheme.bodyLarge),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_period(upload)} · Uploaded ${_day(uploadedAt)}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox.square(
              dimension: 20,
              child: deleting
                  ? const CircularProgressIndicator(strokeWidth: 2)
                  : Icon(Icons.delete_outline_rounded,
                      size: 20, color: cs.error),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  const _ConfirmDialog({required this.title, required this.upload});

  final String title;
  final String upload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(upload,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          Text(
            "Settled transactions won't be deleted and remain untouched.",
            style: theme.textTheme.bodySmall
                ?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: cs.error),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    );
  }
}
