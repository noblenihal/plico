/// What Checkout needs to show one order.
class CheckoutRequest {
  const CheckoutRequest({
    required this.keyId,
    required this.orderId,
    required this.amountPaise,
    required this.description,
    this.name = '',
    this.email = '',
    this.image = '',
  });

  final String keyId;
  final String orderId;
  final int amountPaise;
  final String description;
  final String name;
  final String email;

  /// The logo shown at the top of Checkout.
  final String image;
}

/// How Checkout ended.
sealed class CheckoutResult {
  const CheckoutResult();
}

/// Paid: the server still confirms it with Razorpay before adding credits.
class CheckoutPaid extends CheckoutResult {
  const CheckoutPaid({required this.orderId, required this.paymentId, required this.signature});
  final String orderId;
  final String paymentId;
  final String signature;
}

/// Closed without paying.
class CheckoutCancelled extends CheckoutResult {
  const CheckoutCancelled();
}

class CheckoutFailed extends CheckoutResult {
  const CheckoutFailed(this.message);
  final String message;
}
