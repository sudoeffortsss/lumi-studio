'''
它的核心职责是：根据 Template ID，去仓库里把对应的货找出来，打包发给前端。
'''

# api/services/product_finder.py

import random
from api.core.database import supabase

class ProductFinder:
    """
    [导购服务] Tag-based 推荐系统
    无需中间表，通过 category_tag 自动匹配。
    """
    
    def get_products_for_template(self, template_id: str) -> list[dict]:
        """
        根据模板ID，去数据库捞取对应的商品。
        """
        try:
            # -------------------------------------------------------
            # 第一步：查 templates 表，看看这个妆容用了啥标签
            # -------------------------------------------------------
            template_res = supabase.table("templates")\
                .select("product_tags")\
                .eq("id", template_id)\
                .single()\
                .execute()
            
            # 容错：如果没查到，或者 Tags 是空的
            if not template_res.data or not template_res.data.get("product_tags"):
                print(f"⚠️ Template {template_id} 没找到或没有定义 product_tags。")
                # 兜底：如果没有标签，为了不留白，随机返回 3 个任意商品
                return self.get_all_products(limit=3)
            
            required_tags = template_res.data["product_tags"]
            final_recommendations = []

            print(f"🛍️ 模板 [{template_id}] 需要品类: {required_tags}")

            # -------------------------------------------------------
            # 第二步：拿着标签去 products 表找货
            # -------------------------------------------------------
            for tag in required_tags:
                # 去 products 表找对应 category_tag 的商品
                products_res = supabase.table("products")\
                    .select("id, name, brand, image_url, purchase_link, category_tag")\
                    .eq("category_tag", tag)\
                    .limit(10)\
                    .execute()
                
                items = products_res.data
                
                if items:
                    # 随机选最多 3 个
                    count_to_pick = min(len(items), 3)
                    selected_items = random.sample(items, count_to_pick)
                    final_recommendations.extend(selected_items)
                else:
                    print(f"⚠️ 缺货: 仓库里没找到 [{tag}] 类的商品")

            # 乱序输出
            random.shuffle(final_recommendations)

            print(f"✅ 成功推荐 {len(final_recommendations)} 件商品")
            return final_recommendations

        except Exception as e:
            print(f"❌ 导购推荐失败: {e}")
            return []

    def get_all_products(self, limit=50) -> list:
        """
        获取商品列表 (兜底或商店页使用)
        默认返回 50 个，前端按需截取显示
        """
        try:
            res = supabase.table("products").select("*").limit(limit).execute()
            return res.data if res.data else []
        except Exception as e:
            print(f"❌ 获取所有商品失败: {e}")
            return []

product_finder = ProductFinder()