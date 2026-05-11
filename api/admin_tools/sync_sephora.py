"""
这个脚本扮演“进货员”的角色，负责遍历写死在下面的购物清单（SHOPPING_LIST），调用 RapidAPI 
抓取 Sephora 的最新商品信息（剔除价格），并将其自动同步更新到你的 Supabase products 数据库中。
"""

import time
import requests
from api.core.database import supabase_admin as supabase
from api.core.config import settings

# 🛒 进货清单 (The Master List)

# Key: 对应数据库 products 表里的 category_tag (必须与 Template 表一致)
# Value: 发给 Sephora 的搜索指令

# 1. 进货清单 (The Master List)
# 这里的 Key 严格对应templates 表中的 product_tags
# 这里的 Value 是去 Sephora 搜索的关键词

SHOPPING_LIST = {
    # --- 完全吻合template表中product_tag列的所有关键字，进行相对应搜索 ---
    
    # Row 1
    "lip_liner": "lip liner pencil",
    "matte_foundation": "matte liquid foundation",
    "cool_contour": "cool tone contour stick",
    
    # Row 2
    "brow_gel": "clear brow gel",
    "lip_oil": "hydrating lip oil",
    "concealer": "full coverage concealer",
    
    # Row 3
    "berry_blush": "berry cream blush",
    "highlighter": "liquid highlighter glow",
    "blurred_lip": "soft matte lipstick", # 模拟模糊唇妆效果
    
    # Row 4
    "pastel_pink_blush": "pastel pink blush",
    "mascara": "volumizing mascara black", # 通用睫毛膏
    # highlighter 已在上面定义
    
    # Row 5
    "glitter_shadow": "liquid glitter eyeshadow",
    "false_lashes": "natural false lashes",
    "lip_tint": "lip tint stain",
    
    # Row 6
    "face_gloss": "face gloss highlighter",
    "skin_tint": "skin tint light coverage",
    "tinted_balm": "tinted lip balm",
    
    # Row 7
    "bronzer": "powder bronzer matte",
    "brown_eyeshadow": "brown eyeshadow single",
    "nude_lip_liner": "nude lip liner",
    
    # Row 8
    "black_liner": "black eyeliner pencil",
    "red_lipstick": "classic red lipstick matte",
    "contour_stick": "contour stick",
    
    # Row 9
    "liquid_liner": "waterproof liquid eyeliner black",
    "dark_shadow": "black eyeshadow matte",
    "nude_gloss": "nude lip gloss",
    
    # Row 10
    "smokey_eye_shadow": "smokey eyeshadow palette",
    "nude_lipstick": "nude lipstick matte",
    # mascara 已在上面定义
    
    # Row 11
    "cream_blush": "liquid cream blush",
    "pink_gloss": "pink lip gloss plumping",
    "freckle_pen": "freckle pen faux freckles",

    # Row 12
    "dark_lipstick": "dark burgundy black lipstick matte",

    # --- 🟡 第二批：保留的常用备用 (以防未来用到) ---
    "setting_spray": "setting spray matte",
    "mascara_volume": "volumizing mascara", # 有些模板可能用了带后缀的
    "eyeliner_black": "black eyeliner",

    # --- Brows shade-bearing products (added 2026-05-11 for palette
    # pipeline). brow_gel alone is mostly clear/tinted gel — no real
    # shade variation. Pencils / pomades / powders carry the actual
    # brown shade range users would match against template renders.
    "brow_pencil": "eyebrow pencil",
    "brow_pomade": "brow pomade",
    "brow_powder": "brow powder",
    "tinted_brow_gel": "tinted brow gel",
}

def fetch_and_sync_products():
    """
    每周运行一次的任务：
    遍历清单 -> 搜索 Sephora -> 清洗数据 -> 更新 Supabase (不含价格)
    """
    # 1. 从 settings 中获取配置 (Key 和 Host)
    api_key = settings.RAPID_API_KEY
    api_host = settings.RAPID_API_HOST
    
    # 简单的配置检查
    if not api_key:
        print("❌ 错误: 未能在 settings 中找到 RAPID_API_KEY，请检查 .env 配置。")
        return
    if not api_host:
        print("❌ 错误: 未能在 settings 中找到 RAPID_API_HOST，请检查 .env 配置。")
        return

    print(f"🚀 开始执行选品同步任务 (Target: {api_host})...")
    
    total_synced_count = 0

    for db_tag, search_term in SHOPPING_LIST.items():
        print(f"🔎 [进货中] Tag: {db_tag} | 搜索词: '{search_term}'...")
        
        try:
            # 2. 构造请求 (使用 v2 API endpoint)
            url = f"https://{api_host}/us/products/v2/search"
            
            querystring = {
                "q": search_term,
                "pageSize": "5",   # 每种品类取前 5 个最相关的
                "currentPage": "1"
            }
            
            headers = {
                "X-RapidAPI-Key": api_key,
                "X-RapidAPI-Host": api_host
            }
            
            # 3. 发送请求
            response = requests.get(url, headers=headers, params=querystring)
            
            if response.status_code != 200:
                print(f"⚠️ API 请求失败 ({response.status_code}): {response.text}")
                continue
                
            data = response.json()
            products_to_insert = []
            
            # 4. 数据清洗
            items = data.get("products", [])
            if not items:
                print(f"   ⚠️ 未找到相关商品")
                continue

            for item in items:
                # 获取唯一 ID
                product_id = item.get("productId") or item.get("skuId")
                
                # 获取图片 (尝试获取不同尺寸，没有则跳过)
                image_url = item.get("image450") or item.get("heroImage") or item.get("image")
                
                # 获取跳转链接
                target_url = item.get("targetUrl")
                full_buy_link = f"https://www.sephora.com{target_url}" if target_url else None

                # 只有当 ID、名字和链接都存在时才入库
                if product_id and item.get("displayName") and full_buy_link:
                    product_payload = {
                        "id": str(product_id),  # 确保转为字符串
                        "name": item.get("displayName"),
                        "brand": item.get("brandName"),
                        "image_url": image_url,
                        "purchase_link": full_buy_link,  # DB 字段名是 purchase_link

                        # 核心：打上我们的分类标签
                        "category_tag": db_tag,

                        # 不包含 price 字段
                    }
                    products_to_insert.append(product_payload)

            # 5. 入库 (Upsert)
            if products_to_insert:
                # Upsert: 如果 ID 存在则更新，不存在则插入
                supabase.table("products").upsert(products_to_insert).execute()
                count = len(products_to_insert)
                total_synced_count += count
                print(f"   ✅ 同步成功: {count} 个商品")
            
            # 6. 礼貌休眠 (防止触发 API 速率限制, Basic plan 需要更长间隔)
            time.sleep(3)

        except Exception as e:
            print(f"❌ 同步出错 [{db_tag}]: {str(e)}")

    print(f"\n🎉 任务完成！总计更新/插入商品: {total_synced_count} 个")

if __name__ == "__main__":
    fetch_and_sync_products()