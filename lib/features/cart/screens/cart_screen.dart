import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/cart_item.dart';
import '../../../services/tts_service.dart';
import '../../scanner/screens/scanner_screen.dart';
import '../providers/cart_provider.dart';

class CartScreen extends ConsumerWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const navyDeep = Color(0xFF050F25);
    const navyLight = Color(0xFF0F2042);
    const primaryAmber = Color(0xFFFFA200);

    final cartItems = ref.watch(cartProvider);
    final totalItems = cartItems.fold<int>(0, (sum, i) => sum + i.quantity);

    return Scaffold(
      backgroundColor: navyDeep,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
              decoration: BoxDecoration(
                color: navyDeep,
                border: Border(bottom: BorderSide(color: Colors.white.withAlpha(50))),
              ),
              child: Center(
                child: Semantics(
                  header: true,
                  child: const Text(
                    'MY CART',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2.0,
                    ),
                  ),
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.all(16),
              child: Semantics(
                container: true,
                label: 'Total items in cart: $totalItems',
                child: ExcludeSemantics(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 24),
                    decoration: BoxDecoration(
                      color: navyLight,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: primaryAmber, width: 2),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'TOTAL ITEMS',
                          style: TextStyle(
                            color: Colors.white.withAlpha(180),
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 2.0,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          totalItems.toString(),
                          style: const TextStyle(
                            color: primaryAmber,
                            fontSize: 34,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            Expanded(
              child: cartItems.isEmpty
                  ? Center(
                      child: Semantics(
                        container: true,
                        label: 'Your shopping cart is empty. Double tap Scan New Item below to add groceries.',
                        child: ExcludeSemantics(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.shopping_cart_outlined, size: 80, color: Colors.white.withAlpha(50)),
                              const SizedBox(height: 16),
                              Text(
                                'YOUR CART IS EMPTY',
                                style: TextStyle(
                                  color: Colors.white.withAlpha(150),
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 2.0,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      itemCount: cartItems.length,
                      separatorBuilder: (context, index) => const SizedBox(height: 16),
                      itemBuilder: (context, index) {
                        return _buildCartItemCard(
                          cartItems[index],
                          ref,
                          navyDeep,
                          navyLight,
                          primaryAmber,
                        );
                      },
                    ),
            ),

            // Fixed action bar cleanly docked above the persistent BottomNavigationBar
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              decoration: BoxDecoration(
                color: navyDeep,
                border: Border(top: BorderSide(color: Colors.white.withAlpha(50))),
              ),
              child: Semantics(
                button: true,
                label: 'Scan and Add New Item',
                hint: 'Double tap to open camera scanner',
                child: ElevatedButton(
                  onPressed: () {
                    ref.read(ttsServiceProvider).stop();
                    Navigator.of(context).push(ScannerScreen.route());
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: primaryAmber,
                    foregroundColor: navyDeep,
                    minimumSize: const Size(double.infinity, 64),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    elevation: 8,
                  ),
                  child: const ExcludeSemantics(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.add_circle_rounded, size: 32),
                        SizedBox(width: 12),
                        Text(
                          'ADD NEW ITEM',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 2.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCartItemCard(
    CartItem item,
    WidgetRef ref,
    Color navyDeep,
    Color navyLight,
    Color primaryAmber,
  ) {
    final priceInfo = item.product.displayPrice;

    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: navyDeep,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: primaryAmber.withAlpha(200), width: 3),
          boxShadow: [
            BoxShadow(color: primaryAmber.withAlpha(30), blurRadius: 30),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              header: true,
              container: true,
              label:
                  '${item.product.name}, by ${item.product.brand}. $priceInfo. Quantity: ${item.quantity}.',
              child: ExcludeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.product.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: primaryAmber,
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${item.product.brand} • $priceInfo',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withAlpha(25)),
              ),
              child: Column(
                children: [
                  const ExcludeSemantics(
                    child: Text(
                      'QUANTITY',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2.0,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _QuantityButton(
                        icon: Icons.remove_rounded,
                        semanticLabel: item.quantity <= 1
                            ? 'Remove ${item.product.name} from cart'
                            : 'Decrease quantity of ${item.product.name}, currently ${item.quantity}',
                        onTap: () {
                          HapticFeedback.selectionClick();
                          final nextQty = item.quantity - 1;
                          ref
                              .read(cartProvider.notifier)
                              .updateQuantity(item.product.id, nextQty);
                          ref.read(ttsServiceProvider).announceForTalkBack(
                                nextQty <= 0
                                    ? 'Removed ${item.product.name} from cart'
                                    : '${item.product.name} quantity $nextQty',
                              );
                        },
                        primaryAmber: primaryAmber,
                        navyLight: navyLight,
                      ),
                      Semantics(
                        label: 'Quantity ${item.quantity}',
                        child: ExcludeSemantics(
                          child: Text(
                            item.quantity.toString(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 44,
                              fontWeight: FontWeight.bold,
                              height: 1.0,
                              letterSpacing: -2.0,
                            ),
                          ),
                        ),
                      ),
                      _QuantityButton(
                        icon: Icons.add_rounded,
                        semanticLabel:
                            'Increase quantity of ${item.product.name}, currently ${item.quantity}',
                        onTap: () {
                          HapticFeedback.selectionClick();
                          final nextQty = item.quantity + 1;
                          ref
                              .read(cartProvider.notifier)
                              .updateQuantity(item.product.id, nextQty);
                          ref.read(ttsServiceProvider).announceForTalkBack(
                                '${item.product.name} quantity $nextQty',
                              );
                        },
                        primaryAmber: primaryAmber,
                        navyLight: navyLight,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 56,
              child: Semantics(
                button: true,
                label: 'Remove ${item.product.name} from cart',
                child: OutlinedButton.icon(
                  onPressed: () {
                    HapticFeedback.mediumImpact();
                    ref.read(cartProvider.notifier).removeProduct(item.product.id);
                    ref
                        .read(ttsServiceProvider)
                        .announceForTalkBack('Removed ${item.product.name} from cart');
                  },
                  icon: const ExcludeSemantics(child: Icon(Icons.delete_rounded)),
                  label: const ExcludeSemantics(
                    child: Text(
                      'REMOVE ITEM',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent.shade100,
                    side: BorderSide(color: Colors.redAccent.withAlpha(100), width: 2),
                    backgroundColor: Colors.white.withAlpha(12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuantityButton extends StatelessWidget {
  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final Color primaryAmber;
  final Color navyLight;

  const _QuantityButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    required this.primaryAmber,
    required this.navyLight,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      onTap: onTap,
      child: GestureDetector(
        onTap: onTap,
        child: ExcludeSemantics(
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: navyLight,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withAlpha(76), width: 2),
            ),
            child: Icon(icon, color: Colors.white, size: 36),
          ),
        ),
      ),
    );
  }
}
