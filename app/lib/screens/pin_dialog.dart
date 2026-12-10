import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Asks for the 6-digit PIN shown in the agent's tray menu. Returns null if cancelled.
Future<String?> showPinDialog(BuildContext context, {required String pcName, String? error, String initial = ''}) {
  return showDialog<String>(
    context: context,
    builder: (context) => _PinDialog(pcName: pcName, error: error, initial: initial),
  );
}

class _PinDialog extends StatefulWidget {
  const _PinDialog({required this.pcName, this.error, this.initial = ''});

  final String pcName;
  final String? error;
  final String initial;

  @override
  State<_PinDialog> createState() => _PinDialogState();
}

class _PinDialogState extends State<_PinDialog> {
  late final TextEditingController _c = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    if (_c.text.trim().isEmpty) return;
    Navigator.pop(context, _c.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('PIN for ${widget.pcName}'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Find the PIN in the PC Pulse tray menu on the PC (Show PIN).'),
        const SizedBox(height: 16),
        TextField(
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
          style: const TextStyle(fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.w700),
          textAlign: TextAlign.center,
          decoration: InputDecoration(hintText: '000000', errorText: widget.error, border: const OutlineInputBorder()),
          onSubmitted: (_) => _submit(),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Connect')),
      ],
    );
  }
}
