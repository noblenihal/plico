import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'checkout_types.dart';

const _script = 'https://checkout.razorpay.com/v1/checkout.js';

/// Loads checkout.js the first time someone buys, not on every page load.
Future<void> _load() async {
  if (globalContext.has('Razorpay')) return;
  final doc = globalContext['document'] as JSObject;
  final s = doc.callMethod<JSObject>('createElement'.toJS, 'script'.toJS);
  final loaded = Completer<void>();
  s['src'] = _script.toJS;
  s['onload'] = ((JSAny? _) {
    if (!loaded.isCompleted) loaded.complete();
  }).toJS;
  s['onerror'] = ((JSAny? _) {
    if (!loaded.isCompleted) loaded.completeError(StateError('checkout.js'));
  }).toJS;
  (doc['head'] as JSObject).callMethod<JSAny?>('appendChild'.toJS, s);
  await loaded.future.timeout(const Duration(seconds: 20));
}

String _str(JSObject o, String key) => (o[key] as JSString?)?.toDart ?? '';

/// Web: Razorpay's checkout window over the page.
Future<CheckoutResult> payWithRazorpay(CheckoutRequest r) async {
  try {
    await _load();
  } catch (_) {
    return const CheckoutFailed("Couldn't load the payment window. Check your connection and try again.");
  }
  final done = Completer<CheckoutResult>();
  // A failed attempt keeps the window open for another try; only closing it ends.
  var failed = false;

  final prefill = JSObject()
    ..['name'] = r.name.toJS
    ..['email'] = r.email.toJS;
  final theme = JSObject()..['color'] = '#F59E0B'.toJS;
  final modal = JSObject()
    ..['ondismiss'] = (() {
      if (done.isCompleted) return;
      done.complete(failed
          ? const CheckoutFailed("The payment didn't go through. If money was taken, it will be refunded.")
          : const CheckoutCancelled());
    }).toJS;

  final options = JSObject()
    ..['key'] = r.keyId.toJS
    ..['amount'] = r.amountPaise.toJS
    ..['currency'] = 'INR'.toJS
    ..['order_id'] = r.orderId.toJS
    ..['name'] = 'Plico'.toJS
    ..['description'] = r.description.toJS
    ..['prefill'] = prefill
    ..['theme'] = theme
    ..['modal'] = modal
    ..['handler'] = ((JSObject res) {
      if (done.isCompleted) return;
      done.complete(CheckoutPaid(
        orderId: _str(res, 'razorpay_order_id').isEmpty ? r.orderId : _str(res, 'razorpay_order_id'),
        paymentId: _str(res, 'razorpay_payment_id'),
        signature: _str(res, 'razorpay_signature'),
      ));
    }).toJS;
  if (r.image.isNotEmpty) options['image'] = r.image.toJS;

  try {
    final rzp = (globalContext['Razorpay'] as JSFunction).callAsConstructor<JSObject>(options);
    rzp.callMethod<JSAny?>('on'.toJS, 'payment.failed'.toJS, ((JSAny? _) => failed = true).toJS);
    rzp.callMethod<JSAny?>('open'.toJS);
  } catch (_) {
    return const CheckoutFailed("Couldn't open the payment window. Try again.");
  }
  return done.future;
}
