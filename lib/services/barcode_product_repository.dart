import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../models/product_model.dart';

abstract class BarcodeProductRepository {
  Future<void> initialize();
  Future<Product?> getProductByBarcode(String barcode);
}

class LocalBarcodeProductRepository implements BarcodeProductRepository {
  final Map<String, Product> _products = {};
  bool _initialized = false;

  static String _stripLeadingZeros(String code) =>
      code.replaceFirst(RegExp(r'^0+'), '');

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    try {
      final jsonString =
          await rootBundle.loadString('assets/data/product_barcode_mapping.json');
      final Map<String, dynamic> decoded = json.decode(jsonString);

      decoded.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          final product = Product.fromBarcodeJson(value);
          final cleanKey = key.trim();
          _products[cleanKey] = product;
          if (product.barcode != null && product.barcode!.isNotEmpty) {
            _products[product.barcode!.trim()] = product;
          }
        }
      });
      _initialized = true;
    } catch (e) {
      debugPrint('BarcodeProductRepository initialize warning: $e');
      _initialized = true;
    }
  }

  @override
  Future<Product?> getProductByBarcode(String barcode) async {
    if (!_initialized) {
      await initialize();
    }
    final cleanBarcode = barcode.trim();
    if (cleanBarcode.isEmpty) return null;

    if (_products.containsKey(cleanBarcode)) {
      return _products[cleanBarcode];
    }

    // Match UPC-A (12-digit) <-> EAN-13 (leading-zero 13-digit) equivalents safely
    final strippedTarget = _stripLeadingZeros(cleanBarcode);
    if (strippedTarget.length >= 8) {
      for (final entry in _products.entries) {
        if (_stripLeadingZeros(entry.key) == strippedTarget) {
          return entry.value;
        }
      }
    }

    // Fallback: query OpenFoodFacts for barcodes not yet in the local JSON mapping
    final remoteProduct = await _fetchFromOpenFoodFacts(cleanBarcode);
    if (remoteProduct != null) {
      _products[cleanBarcode] = remoteProduct;
      return remoteProduct;
    }

    return null;
  }

  Future<Product?> _fetchFromOpenFoodFacts(String barcode) async {
    try {
      final uri = Uri.parse(
        'https://world.openfoodfacts.org/api/v2/product/${Uri.encodeComponent(barcode)}.json',
      );
      final response = await http
          .get(uri, headers: const {'User-Agent': 'GroceryVision/1.0'})
          .timeout(const Duration(seconds: 3));

      if (response.statusCode != 200) return null;

      final decoded = json.decode(response.body);
      if (decoded is! Map || decoded['status'] != 1) return null;

      final prod = decoded['product'];
      if (prod is! Map) return null;

      final name = (prod['product_name_en'] ?? prod['product_name'] ?? '')
          .toString()
          .trim();
      if (name.isEmpty) return null;

      final brand = (prod['brands'] ?? 'Unknown Brand')
          .toString()
          .split(',')
          .first
          .trim();
      final category = (prod['categories'] ?? 'Grocery')
          .toString()
          .split(',')
          .first
          .trim();
      final quantity = (prod['quantity'] ?? '').toString().trim();
      final ingredients = (prod['ingredients_text_en'] ??
              prod['ingredients_text'] ??
              'Not available')
          .toString()
          .trim();
      final imageUrl = (prod['image_front_url'] ?? '').toString().trim();

      final nutriments = prod['nutriments'] is Map
          ? Map<String, dynamic>.from(prod['nutriments'] as Map)
          : <String, dynamic>{};
      final calories =
          (nutriments['energy-kcal_100g'] ?? nutriments['energy-kcal'] ?? 0);
      final parsedCalories = (calories is num)
          ? calories.round()
          : (double.tryParse(calories.toString())?.round() ?? 0);

      final nutritionMap = <String, String>{};
      void addNutriment(String label, String key) {
        final v = nutriments[key];
        if (v != null && v.toString().trim().isNotEmpty) {
          nutritionMap[label] = '${v}g';
        }
      }

      addNutriment('Protein', 'proteins_100g');
      addNutriment('Carbs', 'carbohydrates_100g');
      addNutriment('Total Fat', 'fat_100g');
      addNutriment('Sugar', 'sugars_100g');

      final allergensRaw = (prod['allergens_from_ingredients'] ??
              prod['allergens'] ??
              '')
          .toString();
      final allergens = allergensRaw
          .split(',')
          .map((a) => a.replaceAll(RegExp(r'^[a-z]{2}:'), '').trim())
          .where((a) => a.isNotEmpty)
          .toSet()
          .toList();

      return Product(
        id: 'barcode_$barcode',
        name: name,
        brand: brand.isEmpty ? 'Unknown Brand' : brand,
        category: category.isEmpty ? 'Grocery' : category,
        imageUrl: imageUrl,
        calories: parsedCalories,
        servingSize: quantity.isNotEmpty ? 'per 100g ($quantity)' : 'per 100g',
        nutritionInfo: nutritionMap,
        ingredients: ingredients.isEmpty ? 'Not available' : ingredients,
        allergens: allergens,
        size: quantity.isEmpty ? null : quantity,
        netQuantity: quantity.isEmpty ? null : quantity,
        barcode: barcode,
        source: 'barcode',
        isFood: true,
        timestamp: DateTime.now(),
      );
    } catch (e) {
      debugPrint('OpenFoodFacts lookup skipped/failed: $e');
      return null;
    }
  }
}

final barcodeProductRepositoryProvider = Provider<BarcodeProductRepository>((ref) {
  final repo = LocalBarcodeProductRepository();
  repo.initialize();
  return repo;
});
