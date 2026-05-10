#!/usr/bin/env python3
"""
Генератор иконок для iOS приложения
Создает все необходимые размеры из исходной иконки
"""

import os
import sys
from PIL import Image

# Размеры иконок для iOS согласно Contents.json
ICON_SIZES = [
    # iPhone
    (40, "Icon-App-20x20@2x.png"),    # 20x20 @2x
    (60, "Icon-App-20x20@3x.png"),    # 20x20 @3x
    (29, "Icon-App-29x29@1x.png"),    # 29x29 @1x
    (58, "Icon-App-29x29@2x.png"),    # 29x29 @2x
    (87, "Icon-App-29x29@3x.png"),    # 29x29 @3x
    (80, "Icon-App-40x40@2x.png"),    # 40x40 @2x
    (120, "Icon-App-40x40@3x.png"),   # 40x40 @3x
    (120, "Icon-App-60x60@2x.png"),   # 60x60 @2x
    (180, "Icon-App-60x60@3x.png"),   # 60x60 @3x
    
    # iPad
    (20, "Icon-App-20x20@1x.png"),    # 20x20 @1x
    (40, "Icon-App-40x40@1x.png"),    # 40x40 @1x
    (76, "Icon-App-76x76@1x.png"),    # 76x76 @1x
    (152, "Icon-App-76x76@2x.png"),   # 76x76 @2x
    (167, "Icon-App-83.5x83.5@2x.png"), # 83.5x83.5 @2x
    
    # App Store
    (1024, "Icon-App-1024x1024@1x.png"), # 1024x1024 @1x
]

def generate_icons():
    source_path = "assets/images/app_launcher_icon.png"
    output_dir = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
    
    if not os.path.exists(source_path):
        print(f"❌ Исходная иконка не найдена: {source_path}")
        return False
    
    if not os.path.exists(output_dir):
        print(f"❌ Папка для иконок не найдена: {output_dir}")
        return False
    
    try:
        # Открываем исходную иконку
        source_image = Image.open(source_path)
        print(f"✅ Исходная иконка: {source_image.size[0]}x{source_image.size[1]}")
        
        # Конвертируем в RGBA если нужно
        if source_image.mode != 'RGBA':
            source_image = source_image.convert('RGBA')
        
        # Генерируем все размеры
        generated = 0
        for size, filename in ICON_SIZES:
            output_path = os.path.join(output_dir, filename)
            
            # Изменяем размер с высоким качеством
            resized_image = source_image.resize((size, size), Image.Resampling.LANCZOS)
            
            # Сохраняем как PNG
            resized_image.save(output_path, 'PNG', optimize=True)
            print(f"✅ Создана иконка: {filename} ({size}x{size})")
            generated += 1
        
        print(f"\n🎉 Успешно создано {generated} иконок!")
        return True
        
    except Exception as e:
        print(f"❌ Ошибка при генерации иконок: {e}")
        return False

if __name__ == "__main__":
    try:
        from PIL import Image
    except ImportError:
        print("❌ Модуль PIL (Pillow) не установлен")
        print("Установка: pip install Pillow")
        sys.exit(1)
    
    print("🚀 Генерация иконок для iOS...")
    if generate_icons():
        print("✅ Готово! Иконки созданы.")
    else:
        print("❌ Не удалось создать иконки.")
        sys.exit(1)