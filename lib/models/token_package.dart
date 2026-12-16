/// The token packages the app offers, smallest first. On Android each one is
/// the Google Play product `token_<quantity>` and its price comes from Play
/// Console. [price] is display-only for the other platforms — the backend
/// always recomputes the charge from [quantity] (`POST /ai-credits/purchase`),
/// and only accepts these same quantities.
class TokenPackage {
  final int quantity;

  const TokenPackage(this.quantity);

  static const int rupiahPerToken = 1000;

  int get price => quantity * rupiahPerToken;

  /// Product id in Play Console → One-time products.
  String get playProductId => 'token_$quantity';

  static const List<TokenPackage> all = [
    TokenPackage(50),
    TokenPackage(100),
    TokenPackage(150),
    TokenPackage(200),
    TokenPackage(250),
    TokenPackage(500),
    TokenPackage(1000),
  ];
}
