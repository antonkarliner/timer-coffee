import 'package:flutter/services.dart';

/// Each replacement is one UTF-16 code unit, so selection and composing
/// offsets stay valid. Keep codes as text to preserve leading zeroes.
final normalizeDigits = TextInputFormatter.withFunction((_, value) {
  final text = value.text.replaceAllMapped(RegExp('[٠-٩۰-۹]'), (match) {
    final code = match[0]!.codeUnitAt(0);
    return (code - (code >= 0x06F0 ? 0x06F0 : 0x0660)).toString();
  });
  return value.copyWith(text: text);
});

/// Accept decimal keyboards from a different locale than the app. Reject a
/// malformed paste in full instead of quietly saving a prefix as the weight.
TextInputFormatter localizedNumberInput({required bool decimal}) {
  final pattern = decimal ? RegExp(r'^\d*\.?\d*$') : RegExp(r'^\d*$');
  return TextInputFormatter.withFunction((oldValue, newValue) {
    final digits = normalizeDigits.formatEditUpdate(oldValue, newValue);
    final text = digits.text.replaceAll(RegExp('[,٫]'), '.');
    return pattern.hasMatch(text) ? digits.copyWith(text: text) : oldValue;
  });
}
