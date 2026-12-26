'''
Resolves a template into the product recommendations shown beside a look.
'''

# api/services/product_finder.py

import random
from api.core.database import supabase_admin as supabase

class ProductFinder:
    """
    Tag-based recommendation. Templates declare product_tags; products carry
    a category_tag. Matching happens on those, so there is no join table to
    keep in sync.
    """
    
    def get_products_for_template(self, template_id: str) -> list[dict]:
        """
        Fetch the products a template asks for.
        """
        try:
            # -------------------------------------------------------
            # Which categories does this look call for?
            # -------------------------------------------------------
            template_res = supabase.table("templates")\
                .select("product_tags")\
                .eq("id", template_id)\
                .single()\
                .execute()
            
            # No row, or no tags on it.
            if not template_res.data or not template_res.data.get("product_tags"):
                print(f"[Products] {template_id} missing or has no product_tags")
                # Fall back to three arbitrary products rather than an empty
                # shelf. A wrong-but-plausible suggestion beats a blank panel.
                return self.get_all_products(limit=3)
            
            required_tags = template_res.data["product_tags"]
            final_recommendations = []

            print(f"[Products] {template_id} wants categories: {required_tags}")

            # -------------------------------------------------------
            # One query per category.
            # -------------------------------------------------------
            for tag in required_tags:

                products_res = supabase.table("products")\
                    .select("id, name, brand, image_url, purchase_link, category_tag")\
                    .eq("category_tag", tag)\
                    .limit(10)\
                    .execute()
                
                items = products_res.data
                
                if items:
                    # At most three per category.
                    count_to_pick = min(len(items), 3)
                    selected_items = random.sample(items, count_to_pick)
                    final_recommendations.extend(selected_items)
                else:
                    print(f"[Products] nothing stocked for category [{tag}]")

            # Shuffle so the same brand does not always lead.
            random.shuffle(final_recommendations)

            print(f"[Products] returning {len(final_recommendations)} items")
            return final_recommendations

        except Exception as e:
            print(f"[Products] lookup failed: {e}")
            return []

    def get_all_products(self, limit=50) -> list:
        """
        Flat product list for the shop surface and as a fallback.
        Returns up to 50; the client takes what it needs.
        """
        try:
            res = supabase.table("products").select("*").limit(limit).execute()
            return res.data if res.data else []
        except Exception as e:
            print(f"[Products] list failed: {e}")
            return []

product_finder = ProductFinder()