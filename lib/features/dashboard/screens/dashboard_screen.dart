import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../../../main.dart' show appRouteObserver;
import '../../../services/tts_service.dart';
import '../../cart/providers/cart_provider.dart';
import '../../cart/screens/cart_screen.dart';
import '../../history/screens/history_screen.dart';
import '../../profile/screens/profile_screen.dart';
import '../../settings/screens/settings_screen.dart';
import '../providers/mall_provider.dart';
import '../widgets/mall_selector_gate_view.dart';
import 'home_screen.dart';

/// Tracks the active bottom-navigation tab across the entire app shell.
final dashboardTabProvider = StateProvider<int>((ref) => 0);

/// Nested navigator key hosted inside [DashboardScreen] so all pushed screens
/// (Scanner, Product Result, Details, Similar Products, Added to Cart, Error)
/// keep the bottom navigation bar visible underneath.
final GlobalKey<NavigatorState> dashboardNavigatorKey =
    GlobalKey<NavigatorState>();

class DashboardNavigation {
  static const List<String> tabNames = [
    'Home',
    'Scan History',
    'Shopping Cart',
    'Account Profile',
    'Accessibility and Voice Settings',
  ];

  /// Switches to [tabIndex] from any screen, cleanly popping any pushed sub-routes
  /// (such as Scanner or Product Details) back to the root tab container.
  static void switchToTab(WidgetRef ref, int tabIndex) {
    final safeIndex = tabIndex.clamp(0, tabNames.length - 1);
    ref.read(ttsServiceProvider).stop();
    HapticFeedback.selectionClick();

    final nav = dashboardNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      nav.popUntil((route) => route.isFirst);
    }

    ref.read(dashboardTabProvider.notifier).state = safeIndex;
    ref
        .read(ttsServiceProvider)
        .announceForTalkBack('${tabNames[safeIndex]} tab');
  }
}

class DashboardScreen extends ConsumerStatefulWidget {
  final int initialIndex;
  const DashboardScreen({super.key, this.initialIndex = 0});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(dashboardTabProvider.notifier).state = widget.initialIndex;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final currentIndex = ref.watch(dashboardTabProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        // 1. If a sub-screen (Scanner, Result, Details, AddedToCart, etc.) is pushed
        //    inside the shell navigator, pop that sub-screen first!
        final nestedNav = dashboardNavigatorKey.currentState;
        if (nestedNav != null && nestedNav.canPop()) {
          ref.read(ttsServiceProvider).stop();
          nestedNav.pop();
          return;
        }

        // 2. If on a non-Home tab at root level, return to Home tab
        if (currentIndex != 0) {
          DashboardNavigation.switchToTab(ref, 0);
          return;
        }

        // 3. At root Home screen: reset mall confirmation for next launch and exit
        ref.read(mallProvider.notifier).resetMallSelection();
        SystemNavigator.pop();
      },
      child: Scaffold(
        backgroundColor: AppTheme.darkNavy,
        body: Navigator(
          key: dashboardNavigatorKey,
          observers: [appRouteObserver],
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/'),
            builder: (_) => const PopScope(
              canPop: false,
              child: _DashboardRootTabs(),
            ),
          ),
        ),
        bottomNavigationBar: _AccessibleBottomNavBar(
          currentIndex: currentIndex,
          onSelectTab: (index) => DashboardNavigation.switchToTab(ref, index),
        ),
      ),
    );
  }
}

class _DashboardRootTabs extends ConsumerWidget {
  const _DashboardRootTabs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentIndex = ref.watch(dashboardTabProvider);
    final mallState = ref.watch(mallProvider);

    final Widget homeTab = !mallState.isMallConfirmed
        ? const MallSelectorGateView()
        : const HomeScreen();

    return IndexedStack(
      index: currentIndex,
      children: [
        homeTab,
        const HistoryScreen(),
        const CartScreen(),
        const ProfileScreen(),
        const SettingsScreen(),
      ],
    );
  }
}

class _AccessibleBottomNavBar extends ConsumerWidget {
  final int currentIndex;
  final ValueChanged<int> onSelectTab;

  const _AccessibleBottomNavBar({
    required this.currentIndex,
    required this.onSelectTab,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cartItems = ref.watch(cartProvider);
    final totalCartItems =
        cartItems.fold<int>(0, (sum, item) => sum + item.quantity);
    final bottomInset = MediaQuery.of(context).padding.bottom;

    final items = <_NavItemSpec>[
      const _NavItemSpec(
        icon: Icons.home_filled,
        shortLabel: 'HOME',
        semanticLabel: 'Home, Tab 1 of 5',
      ),
      const _NavItemSpec(
        icon: Icons.history_rounded,
        shortLabel: 'HISTORY',
        semanticLabel: 'Scan History, Tab 2 of 5',
      ),
      _NavItemSpec(
        icon: Icons.shopping_cart_rounded,
        shortLabel: 'CART',
        badgeCount: totalCartItems,
        semanticLabel: totalCartItems > 0
            ? 'Shopping Cart, $totalCartItems ${totalCartItems == 1 ? "item" : "items"}, Tab 3 of 5'
            : 'Shopping Cart, empty, Tab 3 of 5',
      ),
      const _NavItemSpec(
        icon: Icons.person_rounded,
        shortLabel: 'PROFILE',
        semanticLabel: 'Account Profile, Tab 4 of 5',
      ),
      const _NavItemSpec(
        icon: Icons.settings_rounded,
        shortLabel: 'SETTINGS',
        semanticLabel: 'Voice and Accessibility Settings, Tab 5 of 5',
      ),
    ];

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Bottom navigation bar',
      child: Container(
        height: 68 + bottomInset,
        padding: EdgeInsets.only(bottom: bottomInset),
        decoration: BoxDecoration(
          color: AppTheme.darkSurface,
          border: Border(
            top: BorderSide(
              color: AppTheme.primaryAmber.withAlpha(70),
              width: 1.5,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(140),
              blurRadius: 16,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: List.generate(items.length, (index) {
            final spec = items[index];
            final isSelected = index == currentIndex;

            return Expanded(
              child: Semantics(
                button: true,
                selected: isSelected,
                label: spec.semanticLabel,
                hint: isSelected
                    ? 'Return to top of ${spec.shortLabel.toLowerCase()}'
                    : 'Double tap to open ${spec.shortLabel.toLowerCase()}',
                onTap: () => onSelectTab(index),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => onSelectTab(index),
                    splashColor: AppTheme.primaryAmber.withAlpha(40),
                    child: ExcludeSemantics(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.primaryAmber.withAlpha(28)
                              : Colors.transparent,
                          border: Border(
                            top: BorderSide(
                              color: isSelected
                                  ? AppTheme.primaryAmber
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Icon(
                                  spec.icon,
                                  size: 26,
                                  color: isSelected
                                      ? AppTheme.primaryAmber
                                      : Colors.white70,
                                ),
                                if (spec.badgeCount > 0)
                                  Positioned(
                                    right: -10,
                                    top: -6,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                        vertical: 1,
                                      ),
                                      constraints: const BoxConstraints(
                                        minWidth: 18,
                                        minHeight: 18,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.primaryAmber,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: AppTheme.darkSurface,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Center(
                                        child: Text(
                                          spec.badgeCount > 99
                                              ? '99+'
                                              : '${spec.badgeCount}',
                                          style: const TextStyle(
                                            color: Colors.black,
                                            fontSize: 10,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              spec.shortLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected
                                    ? AppTheme.primaryAmber
                                    : Colors.white70,
                                fontSize: 11,
                                fontWeight: isSelected
                                    ? FontWeight.w900
                                    : FontWeight.w700,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}

class _NavItemSpec {
  final IconData icon;
  final String shortLabel;
  final String semanticLabel;
  final int badgeCount;

  const _NavItemSpec({
    required this.icon,
    required this.shortLabel,
    required this.semanticLabel,
    this.badgeCount = 0,
  });
}
