import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../models/models.dart';
import 'common_widgets.dart';

class ResolvedBrand {
  final String slug;
  final String displayName;
  final bool isWordmark;
  final Color? signatureColor;

  const ResolvedBrand({
    required this.slug,
    required this.displayName,
    this.isWordmark = true,
    this.signatureColor,
  });

  String get assetPath => 'assets/brands/$slug.svg';
}

/// Resolves the hardware brand (e.g. iQOO, vivo, Samsung, Apple, HP, Dell,
/// Lenovo, ASUS, Gigabyte, MSI, Acer...) from explicit brand/manufacturer hints,
/// device name, model number prefixes, and platform fallback.
ResolvedBrand resolveDeviceBrand({
  String brand = '',
  String name = '',
  String platform = '',
  String deviceType = '',
}) {
  final combined = '$brand $name'.trim();
  final lower = combined.toLowerCase();
  final upper = combined.toUpperCase();

  // Helper to match token or substring safely
  bool has(String s) => lower.contains(s);

  // --- Phone & Tablet brands (check sub-brands BEFORE parent brands!) ---
  // iQOO (vivo sub-brand, model codes like I2214, I2202, I2301, I2401, I2127...)
  if (has('iqoo') ||
      RegExp(r'\bI[12]\d{3}[A-Z]?\b').hasMatch(upper) ||
      RegExp(r'\bPD\d{4}I\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'iqoo',
      displayName: 'iQOO',
      signatureColor: Color(0xFFFFB400),
    );
  }
  // POCO (Xiaomi sub-brand)
  if (has('poco') ||
      RegExp(r'\b(21061110|22021211|23049PCD|23113RKC|24069PC|M2004J19)').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'poco',
      displayName: 'POCO',
      signatureColor: Color(0xFFFFD403),
    );
  }
  // Redmi (Xiaomi sub-brand)
  if (has('redmi') ||
      RegExp(r'\b(M2101K6|2201117|23021RAA|2312DRA|23076RN|22101316)').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'redmi',
      displayName: 'REDMI',
      signatureColor: Color(0xFFFF6900),
    );
  }
  // Realme
  if (has('realme') || RegExp(r'\bRMX\d{4}\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'realme',
      displayName: 'realme',
      signatureColor: Color(0xFFFFC915),
    );
  }
  // OnePlus (check explicit brand first; shared CPH prefixes used by OnePlus 11/12/Nord)
  if (has('oneplus') ||
      has('one plus') ||
      (!has('oppo') &&
          RegExp(r'\b(KB20|LE21|IN20|NE22|PGP1|PHB1|AC20|CPH244|CPH249|CPH257|CPH258|CPH260)\w*').hasMatch(upper))) {
    return const ResolvedBrand(
      slug: 'oneplus',
      displayName: 'OnePlus',
      isWordmark: false,
      signatureColor: Color(0xFFEB0028),
    );
  }
  // OPPO
  if (has('oppo') || RegExp(r'\bCPH\d{4}\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'oppo',
      displayName: 'OPPO',
      signatureColor: Color(0xFF006B3E),
    );
  }
  // vivo (use word boundary so ASUS "Vivobook" never matches vivo!)
  if (RegExp(r'\bVIVO\b').hasMatch(upper) || RegExp(r'\bV[12]\d{3}[A-Z]?\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'vivo',
      displayName: 'vivo',
      signatureColor: Color(0xFF415FFF),
    );
  }
  // Samsung
  if (has('samsung') ||
      has('galaxy') ||
      RegExp(r'\b(SM-|GT-|SC-|SCH-|SGH-)[A-Z0-9]+').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'samsung',
      displayName: 'Samsung',
      signatureColor: Color(0xFF1428A0),
    );
  }
  // Xiaomi
  if (has('xiaomi') ||
      RegExp(r'\b(MI\s|2201122|23127PN|24030PN|21091116|M2012K11)').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'xiaomi',
      displayName: 'Xiaomi',
      isWordmark: false,
      signatureColor: Color(0xFFFF6900),
    );
  }
  // Nothing
  if (has('nothing') || RegExp(r'\b(A063|A065|A142|A015)\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'nothing',
      displayName: 'NOTHING',
    );
  }
  // Apple (iPhone / iPad / MacBook / iMac)
  if (has('apple') || has('iphone') || has('ipad') || has('macbook') || has('imac')) {
    return const ResolvedBrand(
      slug: 'apple',
      displayName: 'Apple',
      isWordmark: false,
    );
  }
  // Google Pixel
  if (has('pixel') || has('google')) {
    return const ResolvedBrand(
      slug: 'google',
      displayName: 'Google',
      isWordmark: false,
      signatureColor: Color(0xFF4285F4),
    );
  }
  // Motorola
  if (has('motorola') || has('moto ') || RegExp(r'\bXT\d{4}\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'motorola',
      displayName: 'Motorola',
      isWordmark: false,
    );
  }
  // Honor
  if (has('honor') || RegExp(r'\b(ANY-|CRT-|ELI-|BVL-)[A-Z0-9]+').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'honor',
      displayName: 'HONOR',
    );
  }
  // Huawei
  if (has('huawei') || RegExp(r'\b(ELS-|VOG-|NOH-|P\d0|MATE\s)').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'huawei',
      displayName: 'HUAWEI',
      isWordmark: false,
      signatureColor: Color(0xFFCF0A2C),
    );
  }
  // Nokia
  if (has('nokia') || RegExp(r'\bTA-\d{4}\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'nokia',
      displayName: 'Nokia',
      signatureColor: Color(0xFF005AFF),
    );
  }
  // Sony Xperia
  if (has('sony') || has('xperia') || RegExp(r'\bXQ-[A-Z0-9]+').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'sony',
      displayName: 'SONY',
    );
  }
  // ROG / Republic of Gamers
  if (has('republic of gamers') || RegExp(r'\bROG\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'republicofgamers',
      displayName: 'ROG',
      isWordmark: false,
      signatureColor: Color(0xFFFF003C),
    );
  }
  // ASUS
  if (has('asus') ||
      has('zenbook') ||
      has('vivobook') ||
      has('zenfone') ||
      has('tuf ') ||
      has('strix')) {
    return const ResolvedBrand(
      slug: 'asus',
      displayName: 'ASUS',
    );
  }
  // Gigabyte / AORUS (motherboards & laptops)
  if (has('gigabyte') ||
      has('aorus') ||
      RegExp(r'\b(B450|B550|B650|B760|X570|X670|Z690|Z790)[A-Z]?\s*(DS3H|GAMING|PRO|ELITE|AORUS|MASTER)').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'gigabyte',
      displayName: 'GIGABYTE',
      signatureColor: Color(0xFF005DAA),
    );
  }
  // MSI (word boundary avoids accidental substring matches)
  if (has('micro-star') ||
      RegExp(r'\bMSI\b').hasMatch(upper) ||
      has('katana') ||
      has('stealth') ||
      has('raider')) {
    return const ResolvedBrand(
      slug: 'msi',
      displayName: 'MSI',
      signatureColor: Color(0xFFFF0000),
    );
  }
  // Lenovo
  if (has('lenovo') || has('thinkpad') || has('ideapad') || has('yoga') || has('legion')) {
    return const ResolvedBrand(
      slug: 'lenovo',
      displayName: 'Lenovo',
      signatureColor: Color(0xFFE2231A),
    );
  }
  // HP
  if (has('hewlett') ||
      RegExp(r'\bHP\b').hasMatch(upper) ||
      has('pavilion') ||
      has('envy') ||
      has('spectre') ||
      has('omen') ||
      has('victus') ||
      has('probook') ||
      has('elitebook')) {
    return const ResolvedBrand(
      slug: 'hp',
      displayName: 'HP',
      isWordmark: false,
      signatureColor: Color(0xFF0096D6),
    );
  }
  // Dell
  if (has('dell') ||
      has('inspiron') ||
      has('latitude') ||
      has('vostro') ||
      has('alienware') ||
      RegExp(r'\bXPS\b').hasMatch(upper)) {
    return const ResolvedBrand(
      slug: 'dell',
      displayName: 'Dell',
      isWordmark: false,
      signatureColor: Color(0xFF007DB8),
    );
  }
  // Acer
  if (has('acer') || has('aspire') || has('nitro') || has('predator') || has('swift')) {
    return const ResolvedBrand(
      slug: 'acer',
      displayName: 'Acer',
      signatureColor: Color(0xFF83B81A),
    );
  }
  // Razer
  if (has('razer') || has('blade ')) {
    return const ResolvedBrand(
      slug: 'razer',
      displayName: 'Razer',
      isWordmark: false,
      signatureColor: Color(0xFF44D62C),
    );
  }
  // Microsoft / Surface
  if (has('microsoft') || has('surface')) {
    return const ResolvedBrand(
      slug: 'microsoft',
      displayName: 'Microsoft',
    );
  }
  // LG
  if (RegExp(r'\bLG\b').hasMatch(upper) || has('lg gram')) {
    return const ResolvedBrand(
      slug: 'lg',
      displayName: 'LG',
      isWordmark: false,
      signatureColor: Color(0xFFA50034),
    );
  }
  // Toshiba / Dynabook
  if (has('toshiba') || has('dynabook')) {
    return const ResolvedBrand(
      slug: 'toshiba',
      displayName: 'Toshiba',
    );
  }
  // Fujitsu
  if (has('fujitsu')) {
    return const ResolvedBrand(
      slug: 'fujitsu',
      displayName: 'Fujitsu',
    );
  }
  // HTC
  if (has('htc')) {
    return const ResolvedBrand(slug: 'htc', displayName: 'HTC');
  }
  // Meizu
  if (has('meizu')) {
    return const ResolvedBrand(slug: 'meizu', displayName: 'Meizu');
  }
  // Sharp / Aquos
  if (has('sharp') || has('aquos')) {
    return const ResolvedBrand(slug: 'sharp', displayName: 'Sharp');
  }
  // Panasonic
  if (has('panasonic') || has('toughbook')) {
    return const ResolvedBrand(slug: 'panasonic', displayName: 'Panasonic');
  }
  // Intel / AMD fallback if explicit
  if (has('intel')) {
    return const ResolvedBrand(slug: 'intel', displayName: 'Intel', signatureColor: Color(0xFF0071C5));
  }
  if (has('amd')) {
    return const ResolvedBrand(slug: 'amd', displayName: 'AMD', signatureColor: Color(0xFFED1C24));
  }

  // Platform fallback
  final plat = platform.toLowerCase();
  if (plat == 'android' || deviceType.toLowerCase().contains('phone') || deviceType.toLowerCase().contains('tablet')) {
    return const ResolvedBrand(
      slug: 'android',
      displayName: 'Android',
      isWordmark: false,
      signatureColor: Color(0xFF3DDC84),
    );
  }
  return const ResolvedBrand(
    slug: 'windows',
    displayName: 'Windows',
    isWordmark: false,
    signatureColor: Color(0xFF0078D4),
  );
}

ResolvedBrand resolveBrandForDevice(DeviceInfoModel device) => resolveDeviceBrand(
      brand: device.brand,
      name: device.name,
      platform: device.platform,
      deviceType: device.deviceType,
    );

/// Crisp bundled SVG vector logo tinted to match the active theme or signature color.
class DeviceBrandLogo extends StatelessWidget {
  final ResolvedBrand brand;
  final double width;
  final double height;
  final Color? color;
  final String? fallbackDeviceType;
  final String? fallbackPlatform;

  const DeviceBrandLogo({
    super.key,
    required this.brand,
    required this.width,
    required this.height,
    this.color,
    this.fallbackDeviceType,
    this.fallbackPlatform,
  });

  factory DeviceBrandLogo.forDevice(
    DeviceInfoModel device, {
    Key? key,
    required double width,
    required double height,
    Color? color,
  }) {
    return DeviceBrandLogo(
      key: key,
      brand: resolveBrandForDevice(device),
      width: width,
      height: height,
      color: color,
      fallbackDeviceType: device.deviceType,
      fallbackPlatform: device.platform,
    );
  }

  @override
  Widget build(BuildContext context) {
    final tint = color ?? Theme.of(context).colorScheme.onSurface;
    return SizedBox(
      width: width,
      height: height,
      child: Center(
        child: SvgPicture.asset(
          brand.assetPath,
          width: width,
          height: height,
          fit: BoxFit.contain,
          colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
          placeholderBuilder: (_) => Icon(
            deviceTypeIcon(fallbackDeviceType ?? '', fallbackPlatform ?? ''),
            size: height * 0.8,
            color: tint,
          ),
        ),
      ),
    );
  }
}
