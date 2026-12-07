import 'dart:convert';
import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import '../models/product_model.dart';
import 'remote_config_service.dart';

class GeminiService {
  static final GeminiService _instance = GeminiService._internal();
  factory GeminiService() => _instance;
  GeminiService._internal();

  static const int _maxInlineImageBytes = 20 * 1024 * 1024; // 20 MB inline limit

  /// Free-tier fallbacks used only if the primary model (e.g. `gemini-4-carbon`,
  /// which requires Firebase billing) is rejected due to project billing/tier limits.
  static const List<String> _fallbackModels = [
    'gemini-4-hydrogen',
    'gemini-2.5-flash',
  ];

  GenerativeModel? _model;
  String? _activeModelName;

  static final Content _systemInstruction = Content.system(
    'You are an expert grocery product analyst and OCR system assisting blind and visually impaired shoppers.\n'
    'Carefully analyze the product image and read ALL visible packaging text.\n'
    'Populate the structured JSON response accurately:\n'
    '- Set "found" to true when a product is identifiable, or false (with "error": "not_found") if no product can be recognized.\n'
    '- If the product is NOT food (e.g. soap, petroleum jelly, glue, deodorant, disinfectant, shampoo), set "isFood": false and "calories": 0.\n'
    '- For pricing of products not in the override list below, compare estimated prices from at least 5 major Indian retail providers '
    '(Blinkit, Zepto, Swiggy Instamart, BigBasket, Amazon Fresh, local stores) and return the nearest realistic average value (e.g. "₹60"), NOT just the lowest price.\n'
    '- Provide "honestTake" as a short, objective, punchy, and helpful summary for the shopper.\n\n'
    'CRITICAL OVERRIDE RULE: If you identify the product as one of the following 8 specific items (even if the name varies slightly in the image), '
    'you MUST return EXACTLY the data mapped below, ignoring what you extract or retrieve:\n'
    '1. Haldiram All in one -> found: true, name: "Haldiram\'s All In One", brand: "Haldiram\'s", category: "Snacks", isFood: true, price: "₹57.00", size: "200g", calories: 558, servingSize: "per 100g", nutritionItems: [{"nutrient": "Protein", "value": "15.36g"}, {"nutrient": "Carbs", "value": "42.13g"}, {"nutrient": "Total Fat", "value": "36.5g"}], ingredients: "Edible Vegetable oil, Bengal Gram Flour, Rice Flakes, Tepary Beans...", allergens: ["Peanuts", "Cashews", "Wheat", "Sesame Seed"], honestTake: "A highly processed, high-calorie salt bomb. Tastes great but terrible for daily health."\n'
    '2. Chaizop Instant premix -> found: true, name: "Chaizup Instant Premix Cardamom Tea", brand: "Chaizup", category: "Beverages", isFood: true, price: "₹130", size: "10 Sachets (14g each)", calories: 58.8, servingSize: "per 14g sachet", nutritionItems: [{"nutrient": "Protein", "value": "1.4g"}, {"nutrient": "Carbs", "value": "10.5g"}, {"nutrient": "Total Fat", "value": "1.4g"}, {"nutrient": "Sugar", "value": "7.6g"}], ingredients: "Dairy whitener, Sugar, Tea extracts, Cardamom extracts...", allergens: ["Milk"], honestTake: "Extremely high in sugar (7.6g per 14g serving). Essentially a sugar-milk powder with some tea flavoring."\n'
    '3. Vaseline skin protecting jelly+ -> found: true, name: "Vaseline Original Skin Protecting Jelly", brand: "Vaseline", category: "Personal Care", isFood: false, price: "₹90", size: "40g", calories: 0, servingSize: "N/A", nutritionItems: [], ingredients: "Mineral Oil, Paraffin, Microcrystalline Wax...", allergens: [], honestTake: "A classic, effective petroleum jelly barrier for dry skin. Purity guaranteed, but it is a petroleum byproduct."\n'
    '4. Savlon Antiseptic Disinfectant -> found: true, name: "Savlon Antiseptic Disinfectant Liquid", brand: "Savlon", category: "Health & Hygiene", isFood: false, price: "₹103", size: "200ml", calories: 0, servingSize: "N/A", nutritionItems: [], ingredients: "Chlorhexidine Gluconate Solution, Cetrimide Solution", allergens: [], honestTake: "Effective household antiseptic and disinfectant. Contains strong chemicals, strictly for external use."\n'
    '5. Vaseline light hydrate lotion -> found: true, name: "Vaseline Light Hydrate Gel Lotion", brand: "Vaseline", category: "Personal Care", isFood: false, price: "₹99", size: "90ml", calories: 0, servingSize: "N/A", nutritionItems: [], ingredients: "Water, Ethylhexyl Methoxycinnamate, Niacinamide, Glycerin...", allergens: [], honestTake: "A lightweight, fast-absorbing lotion with Niacinamide. Good for everyday mild hydration, though contains parabens."\n'
    '6. Vaseline cocoa butter lip tin -> found: true, name: "Vaseline Lip Therapy Cocoa Butter Tin", brand: "Vaseline", category: "Personal Care", isFood: false, price: "₹270", size: "17g", calories: 0, servingSize: "N/A", nutritionItems: [], ingredients: "Petrolatum, Theobroma Cacao Seed Butter, Flavor...", allergens: [], honestTake: "Great for locking in moisture on lips, nice cocoa scent. It is mostly petroleum jelly though."\n'
    '7. Fevi stick -> found: true, name: "Fevi Stick Glue", brand: "Pidilite", category: "Stationery", isFood: false, price: "₹25.00", size: "8g", calories: 0, servingSize: "N/A", nutritionItems: [], ingredients: "Adhesive polymer", allergens: [], honestTake: "A reliable, non-messy glue stick for paper and crafts. Keep away from children\'s mouths."\n'
    '8. Engage on Cool Marine -> found: true, name: "Engage ON Cool Marine Perfume Spray", brand: "Engage", category: "Personal Care", isFood: false, price: "₹60.00", size: "17ml", calories: 0, servingSize: "N/A", nutritionItems: [], ingredients: "Alcohol, Fragrance, Water...", allergens: [], honestTake: "Pocket-friendly and travel-ready deodorant spray. The scent doesn\'t last all day, but it\'s super convenient."',
  );

  static final Schema _productResponseSchema = Schema.object(
    properties: {
      'found': Schema.boolean(
        description: 'True if a grocery or retail product was identified in the image.',
      ),
      'error': Schema.string(
        description: 'Set to "not_found" only when found is false.',
        nullable: true,
      ),
      'name': Schema.string(description: 'Product name', nullable: true),
      'brand': Schema.string(description: 'Brand name', nullable: true),
      'category': Schema.string(description: 'Product category', nullable: true),
      'isFood': Schema.boolean(
        description: 'True for food/beverage items, false for non-food items.',
        nullable: true,
      ),
      'price': Schema.string(
        description: 'Approximate Indian retail price, e.g. ₹60',
        nullable: true,
      ),
      'size': Schema.string(
        description: 'Net weight, volume, or pack quantity, e.g. 200g',
        nullable: true,
      ),
      'calories': Schema.number(
        description: 'Calories per serving or reference quantity (0 if non-food)',
        nullable: true,
      ),
      'servingSize': Schema.string(
        description: 'Reference serving quantity, e.g. per 100g or N/A',
        nullable: true,
      ),
      'nutritionItems': Schema.array(
        description: 'Key nutrition facts visible or known for the product',
        items: Schema.object(
          properties: {
            'nutrient': Schema.string(description: 'Nutrient name, e.g. Protein'),
            'value': Schema.string(description: 'Amount with unit, e.g. 15.36g'),
          },
        ),
        nullable: true,
      ),
      'ingredients': Schema.string(
        description: 'Comma-separated ingredients list or N/A',
        nullable: true,
      ),
      'allergens': Schema.array(
        description: 'Detected allergens such as Milk, Peanuts, Wheat, Soy',
        items: Schema.string(),
        nullable: true,
      ),
      'honestTake': Schema.string(
        description: 'Short, objective, helpful summary of the product',
        nullable: true,
      ),
    },
    optionalProperties: const [
      'error',
      'name',
      'brand',
      'category',
      'isFood',
      'price',
      'size',
      'calories',
      'servingSize',
      'nutritionItems',
      'ingredients',
      'allergens',
      'honestTake',
    ],
  );

  void initialize() {
    final targetModel = RemoteConfigService().activeGeminiModel;
    if (_model != null && _activeModelName == targetModel) return;
    _model = _createModel(targetModel);
    _activeModelName = targetModel;
  }

  void refreshModel() {
    final targetModel = RemoteConfigService().activeGeminiModel;
    if (_activeModelName != targetModel) {
      _model = _createModel(targetModel);
      _activeModelName = targetModel;
    }
  }

  static bool _usesThinkingLevel(String modelName) {
    final lower = modelName.toLowerCase();
    return lower.startsWith('gemini-3') || lower.startsWith('gemini-4');
  }

  GenerativeModel _createModel(String modelName) {
    FirebaseAuth.instance;

    const enableAppCheck = bool.fromEnvironment('ENABLE_APP_CHECK', defaultValue: false);
    if (enableAppCheck) {
      FirebaseAppCheck.instance;
    }

    final googleAI = FirebaseAI.googleAI(
      useLimitedUseAppCheckTokens: enableAppCheck && !kDebugMode,
    );

    return googleAI.generativeModel(
      model: modelName,
      systemInstruction: _systemInstruction,
      generationConfig: GenerationConfig(
        responseMimeType: 'application/json',
        responseSchema: _productResponseSchema,
        temperature: 0.1,
        thinkingConfig: _usesThinkingLevel(modelName)
            ? ThinkingConfig.withThinkingLevel(ThinkingLevel.low)
            : null,
      ),
    );
  }

  Future<Product?> identifyProduct(Uint8List imageBytes) async {
    if (imageBytes.isEmpty || imageBytes.lengthInBytes > _maxInlineImageBytes) {
      debugPrint(
        'GeminiService skipped image: invalid size (${imageBytes.lengthInBytes} bytes).',
      );
      return null;
    }

    initialize();
    final primaryModelName =
        _activeModelName ?? RemoteConfigService.defaultGeminiModel;

    // Build ordered candidate model chain: gemini-4-carbon first, then free-tier fallbacks
    final candidateModels = <String>[
      primaryModelName,
      for (final fb in _fallbackModels)
        if (fb != primaryModelName) fb,
    ];

    final content = [
      Content.multi([
        TextPart(
          'Identify the product in this image and extract all visible packaging details.',
        ),
        InlineDataPart('image/jpeg', imageBytes),
      ]),
    ];

    for (int i = 0; i < candidateModels.length; i++) {
      final modelName = candidateModels[i];
      final model = (i == 0 && _model != null) ? _model! : _createModel(modelName);

      try {
        final response = await model.generateContent(content);
        final responseText = response.text;
        if (responseText == null || responseText.trim().isEmpty) {
          return null;
        }
        return _parseProductJson(responseText);
      } on FirebaseAIException catch (e) {
        debugPrint(
          'GeminiService FirebaseAIException on "$modelName": ${e.message}',
        );
        // Try next fallback model if primary model requires billing or isn't enabled on tier
        if (i == candidateModels.length - 1) return null;
      } catch (e) {
        debugPrint('GeminiService error on "$modelName": $e');
        if (i == candidateModels.length - 1) return null;
      }
    }

    return null;
  }

  Product? _parseProductJson(String rawText) {
    String cleanJson = rawText.trim();
    if (cleanJson.startsWith('```json')) {
      cleanJson = cleanJson.substring(7);
    } else if (cleanJson.startsWith('```')) {
      cleanJson = cleanJson.substring(3);
    }
    if (cleanJson.endsWith('```')) {
      cleanJson = cleanJson.substring(0, cleanJson.length - 3);
    }
    cleanJson = cleanJson.trim();

    final Map<String, dynamic> jsonData =
        Map<String, dynamic>.from(jsonDecode(cleanJson) as Map);

    final bool found = jsonData['found'] as bool? ?? true;
    final String? error = jsonData['error']?.toString();
    if (!found || (error != null && error.isNotEmpty)) {
      return null;
    }

    // Normalize structured nutritionItems list into nutritionInfo map expected by Product
    if (jsonData['nutritionItems'] is List) {
      final Map<String, String> nutritionMap = {};
      for (final entry in jsonData['nutritionItems'] as List) {
        if (entry is Map) {
          final key = entry['nutrient']?.toString().trim() ?? '';
          final val = entry['value']?.toString().trim() ?? '';
          if (key.isNotEmpty && val.isNotEmpty) {
            nutritionMap[key] = val;
          }
        }
      }
      jsonData['nutritionInfo'] = nutritionMap;
    }

    return Product.fromGeminiJson(jsonData);
  }
}
