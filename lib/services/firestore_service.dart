import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../models/product_model.dart';
import '../models/cart_item.dart';

class FirestoreService {
  static final FirestoreService _instance = FirestoreService._internal();
  factory FirestoreService() => _instance;
  FirestoreService._internal();

  /// Maximum operations per WriteBatch (Firestore hard limit is 500).
  static const int _maxBatchOps = 450;

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  static String _sanitizeDocId(String rawId) {
    final cleaned = rawId.trim().replaceAll('/', '_');
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'item_${DateTime.now().millisecondsSinceEpoch}';
    }
    return cleaned.length <= 150 ? cleaned : cleaned.substring(0, 150);
  }

  CollectionReference<Map<String, dynamic>> _cartRef(String uid) =>
      _db.collection('users').doc(uid).collection('cart');

  CollectionReference<Map<String, dynamic>> _scanHistoryRef(String uid) =>
      _db.collection('users').doc(uid).collection('scanHistory');

  Future<void> saveCart(List<CartItem> items) async {
    final uid = _uid;
    if (uid == null) return;

    try {
      final cartRef = _cartRef(uid);
      final existing = await cartRef.get();

      final incomingByDocId = <String, CartItem>{
        for (final item in items) _sanitizeDocId(item.product.id): item,
      };

      final ops = <void Function(WriteBatch)>[];

      // Delete only removed items rather than wiping every document blindly
      for (final doc in existing.docs) {
        if (!incomingByDocId.containsKey(doc.id)) {
          ops.add((batch) => batch.delete(doc.reference));
        }
      }

      // Upsert active items with bounded positive quantities
      for (final entry in incomingByDocId.entries) {
        final item = entry.value;
        final safeQty = item.quantity.clamp(1, 999);
        final docRef = cartRef.doc(entry.key);
        ops.add(
          (batch) => batch.set(docRef, {
            'product': item.product.toFirestore(),
            'quantity': safeQty,
            'updatedAt': FieldValue.serverTimestamp(),
          }),
        );
      }

      await _commitOperationsInChunks(ops);
    } catch (e) {
      debugPrint('FirestoreService.saveCart warning: $e');
    }
  }

  Future<List<CartItem>> loadCart() async {
    final uid = _uid;
    if (uid == null) return [];

    try {
      final snapshot = await _cartRef(uid).get();
      final items = <CartItem>[];

      for (final doc in snapshot.docs) {
        final data = doc.data();
        final rawProduct = data['product'];
        if (rawProduct is! Map) continue;
        final product = Product.fromFirestore(
          Map<String, dynamic>.from(rawProduct),
        );
        final quantity = ((data['quantity'] as num?)?.toInt() ?? 1).clamp(1, 999);
        items.add(CartItem(product: product, quantity: quantity));
      }
      return items;
    } catch (e) {
      debugPrint('FirestoreService.loadCart warning: $e');
      return [];
    }
  }

  Future<void> logScan(Product product) async {
    final uid = _uid;
    if (uid == null) return;

    try {
      await _scanHistoryRef(uid).add({
        'product': product.toFirestore(),
        'scannedAt': FieldValue.serverTimestamp(),
      });
    } catch (e) {
      debugPrint('FirestoreService.logScan warning: $e');
    }
  }

  Future<List<Map<String, dynamic>>> getRecentScans() async {
    final uid = _uid;
    if (uid == null) return [];

    try {
      final snapshot = await _scanHistoryRef(uid)
          .orderBy('scannedAt', descending: true)
          .limit(20)
          .get();

      final scans = <Map<String, dynamic>>[];
      for (final doc in snapshot.docs) {
        final data = doc.data();
        final rawProduct = data['product'];
        if (rawProduct is! Map) continue;
        scans.add({
          'product': Product.fromFirestore(Map<String, dynamic>.from(rawProduct)),
          'scannedAt': data['scannedAt'] is Timestamp
              ? (data['scannedAt'] as Timestamp).toDate()
              : null,
        });
      }
      return scans;
    } catch (e) {
      debugPrint('FirestoreService.getRecentScans warning: $e');
      return [];
    }
  }

  /// Purges all Firestore documents owned by [uid] (`cart`, `scanHistory`, and
  /// root user document) while authenticated, fulfilling Firebase DPA / store
  /// account-deletion data erasure requirements.
  Future<void> deleteAllUserData({String? uid}) async {
    final targetUid = uid ?? _uid;
    if (targetUid == null) return;

    await _deleteCollectionInBatches(_cartRef(targetUid));
    await _deleteCollectionInBatches(_scanHistoryRef(targetUid));
    await _db.collection('users').doc(targetUid).delete();
  }

  Future<void> _deleteCollectionInBatches(
    CollectionReference<Map<String, dynamic>> collection,
  ) async {
    while (true) {
      final snapshot = await collection.limit(_maxBatchOps).get();
      if (snapshot.docs.isEmpty) break;

      final batch = _db.batch();
      for (final doc in snapshot.docs) {
        batch.delete(doc.reference);
      }
      await batch.commit();

      if (snapshot.docs.length < _maxBatchOps) break;
    }
  }

  Future<void> _commitOperationsInChunks(
    List<void Function(WriteBatch)> operations,
  ) async {
    if (operations.isEmpty) return;

    for (int i = 0; i < operations.length; i += _maxBatchOps) {
      final batch = _db.batch();
      final end = (i + _maxBatchOps < operations.length)
          ? i + _maxBatchOps
          : operations.length;
      for (int j = i; j < end; j++) {
        operations[j](batch);
      }
      await batch.commit();
    }
  }
}
