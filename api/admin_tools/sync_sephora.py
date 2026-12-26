"""
Restocks the products table.

Walks the hardcoded shopping list below, searches Sephora through RapidAPI for
each category, and upserts what comes back into Supabase. Price is deliberately
dropped: it goes stale faster than anything else here, and a wrong price shown
next to a recommendation is worse than no price at all.
"""

import time
import requests
from api.core.database import supabase_admin as supabase
from api.core.config import settings

# The master list

# Key: the category_tag on products. Must match what templates ask for.
# Value: the search term sent to Sephora.

# The master list
# Keys correspond exactly to product_tags on the templates table.
# Values are the Sephora search terms.

SHOPPING_LIST = {
    # One entry per product_tag currently used by a template.
    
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
    "blurred_lip": "soft matte lipstick", # approximates the blurred-lip look
    
    # Row 4
    "pastel_pink_blush": "pastel pink blush",
    "mascara": "volumizing mascara black", # generic
    # highlighter is defined above
    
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
    # mascara is defined above
    
    # Row 11
    "cream_blush": "liquid cream blush",
    "pink_gloss": "pink lip gloss plumping",
    "freckle_pen": "freckle pen faux freckles",

    # Row 12
    "dark_lipstick": "dark burgundy black lipstick matte",

    # Kept for tags a future template might ask for.
    "setting_spray": "setting spray matte",
    "mascara_volume": "volumizing mascara", # some templates use the suffixed form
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
    Runs once a day: walk the list, search, clean, upsert. No price is stored.
    """
    # Credentials
    api_key = settings.RAPID_API_KEY
    api_host = settings.RAPID_API_HOST
    

    if not api_key:
        print("RAPID_API_KEY is not set; check api/.env")
        return
    if not api_host:
        print("RAPID_API_HOST is not set; check api/.env")
        return

    print(f"[Sephora] syncing against {api_host}")
    
    total_synced_count = 0

    for db_tag, search_term in SHOPPING_LIST.items():
        print(f"[Sephora] {db_tag}: searching '{search_term}'")
        
        try:
            # v2 endpoint
            url = f"https://{api_host}/us/products/v2/search"
            
            querystring = {
                "q": search_term,
                "pageSize": "5",   # top 5 per category
                "currentPage": "1"
            }
            
            headers = {
                "X-RapidAPI-Key": api_key,
                "X-RapidAPI-Host": api_host
            }
            

            response = requests.get(url, headers=headers, params=querystring)
            
            if response.status_code != 200:
                print(f"[Sephora] request failed ({response.status_code}): {response.text}")
                continue
                
            data = response.json()
            products_to_insert = []
            
            # Clean what came back
            items = data.get("products", [])
            if not items:
                print("   nothing found")
                continue

            for item in items:

                product_id = item.get("productId") or item.get("skuId")
                
                # Image, whichever size is present
                image_url = item.get("image450") or item.get("heroImage") or item.get("image")
                

                target_url = item.get("targetUrl")
                full_buy_link = f"https://www.sephora.com{target_url}" if target_url else None

                # Skip anything missing an id, a name or a link: a card that
                # cannot be tapped is worse than one fewer card.
                if product_id and item.get("displayName") and full_buy_link:
                    product_payload = {
                        "id": str(product_id),  # ids arrive as ints sometimes
                        "name": item.get("displayName"),
                        "brand": item.get("brandName"),
                        "image_url": image_url,
                        "purchase_link": full_buy_link,  

                        # The tag is what joins this to a template.
                        "category_tag": db_tag,

                        # No price. See the module docstring.
                    }
                    products_to_insert.append(product_payload)


            if products_to_insert:
                # Upsert on id, so a re-run refreshes rather than duplicates.
                supabase.table("products").upsert(products_to_insert).execute()
                count = len(products_to_insert)
                total_synced_count += count
                print(f"   upserted {count} products")
            
            # Sleep between categories. The Basic plan rate-limits hard.
            time.sleep(3)

        except Exception as e:
            print(f"[Sephora] {db_tag} failed: {e}")

    print(f"\n[Sephora] done, {total_synced_count} products upserted")

if __name__ == "__main__":
    fetch_and_sync_products()