import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:locoshare/widgets/brand_logo.dart';

void main() {
  test('resolveDeviceBrand maps phone, tablet, laptop, and desktop models to bundled SVGs', () {
    final cases = <(String brand, String name, String platform, String type, String expectedSlug)>[
      ('', 'I2214', 'Android', 'Phone', 'iqoo'),
      ('vivo I2214', 'I2214', 'Android', 'Phone', 'iqoo'),
      ('iQOO vivo I2214', 'I2214', 'Android', 'Phone', 'iqoo'),
      ('vivo V2307', 'V2307', 'Android', 'Phone', 'vivo'),
      ('', 'SM-S928B', 'Android', 'Phone', 'samsung'),
      ('', 'RMX3890', 'Android', 'Phone', 'realme'),
      ('', '23049PCD8I', 'Android', 'Phone', 'poco'),
      ('', '2312DRAABG', 'Android', 'Phone', 'redmi'),
      ('', 'OnePlus 12', 'Android', 'Phone', 'oneplus'),
      ('', 'CPH2573', 'Android', 'Phone', 'oneplus'),
      ('OPPO', 'CPH2415', 'Android', 'Phone', 'oppo'),
      ('', 'A065', 'Android', 'Phone', 'nothing'),
      ('', 'Pixel 9 Pro', 'Android', 'Phone', 'google'),
      ('', 'iPhone 16 Pro', 'iOS', 'Phone', 'apple'),
      ('', 'iPad Pro', 'iOS', 'Tablet', 'apple'),
      ('Gigabyte Technology Co., Ltd. B550M DS3H', 'Azad', 'Windows', 'Desktop', 'gigabyte'),
      ('HP HP Pavilion Laptop', 'Work-PC', 'Windows', 'Laptop', 'hp'),
      ('Dell Inc. XPS 15', 'Dell-Laptop', 'Windows', 'Laptop', 'dell'),
      ('LENOVO ThinkPad X1', 'Office', 'Windows', 'Laptop', 'lenovo'),
      ('ASUSTeK COMPUTER INC. ROG Zephyrus', 'Gamer', 'Windows', 'Laptop', 'republicofgamers'),
      ('ASUSTeK COMPUTER INC. Vivobook', 'Home', 'Windows', 'Laptop', 'asus'),
      ('Acer Nitro V15', 'AcerPC', 'Windows', 'Laptop', 'acer'),
      ('Micro-Star International Katana', 'MSIPC', 'Windows', 'Laptop', 'msi'),
      ('Microsoft Corporation Surface Pro', 'Surface', 'Windows', 'Tablet', 'microsoft'),
      ('', 'Unknown Phone', 'Android', 'Phone', 'android'),
      ('', 'Custom PC', 'Windows', 'Desktop', 'windows'),
    ];

    for (final (brand, name, platform, type, expected) in cases) {
      final resolved = resolveDeviceBrand(
        brand: brand,
        name: name,
        platform: platform,
        deviceType: type,
      );
      expect(
        resolved.slug,
        expected,
        reason: 'Failed for brand="$brand" name="$name" -> got ${resolved.slug}',
      );
      expect(
        File(resolved.assetPath).existsSync(),
        isTrue,
        reason: 'Missing bundled SVG file: ${resolved.assetPath}',
      );
    }
  });
}
