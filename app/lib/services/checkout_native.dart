import 'dart:async';

import 'package:razorpay_flutter/razorpay_flutter.dart';

import 'checkout_types.dart';

/// Android: Razorpay's own screen, which can hand off to UPI apps.
Future<CheckoutResult> payWithRazorpay(CheckoutRequest r) {
  final done = Completer<CheckoutResult>();
  final rp = Razorpay();
  void finish(CheckoutResult result) {
    if (!done.isCompleted) done.complete(result);
    rp.clear();
  }

  rp.on(Razorpay.EVENT_PAYMENT_SUCCESS, (PaymentSuccessResponse s) {
    finish(CheckoutPaid(orderId: s.orderId ?? r.orderId, paymentId: s.paymentId ?? '', signature: s.signature ?? ''));
  });
  rp.on(Razorpay.EVENT_PAYMENT_ERROR, (PaymentFailureResponse f) {
    finish(f.code == Razorpay.PAYMENT_CANCELLED
        ? const CheckoutCancelled()
        : const CheckoutFailed("The payment didn't go through. If money was taken, it will be refunded."));
  });
  rp.on(Razorpay.EVENT_EXTERNAL_WALLET, (ExternalWalletResponse _) {});
  try {
    rp.open({
      'key': r.keyId,
      'amount': r.amountPaise,
      'currency': 'INR',
      'order_id': r.orderId,
      'name': 'Plico',
      'description': r.description,
      if (r.image.isNotEmpty) 'image': r.image,
      'prefill': {'name': r.name, 'email': r.email},
      'theme': {'color': '#F59E0B'},
    });
  } catch (_) {
    finish(const CheckoutFailed("Couldn't open the payment screen. Try again."));
  }
  return done.future;
}
