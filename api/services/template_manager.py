'''
它的工作是：拿着 template_id (比如 strawberry_girl_001) 去 Supabase 问：“对应的 Prompt 是什么？”
'''
from api.core.database import supabase

class TemplateManager:
    """
    专门负责管理提示词和模板数据
    """
    
    def get_prompt_by_id(self, template_id: str) -> str:
        """
        根据 ID 去 Supabase 查 prompt
        """
        try:
            # 1. 去 'templates' 表查询
            # .select("ai_prompt") 只查我们需要的那一列，节省流量
            # .eq("id", template_id) 相当于 WHERE id = template_id
            # .single() 告诉 Supabase 我只要一条数据，别给我返回列表
            response = supabase.table("templates")\
                .select("ai_prompt")\
                .eq("id", template_id)\
                .single()\
                .execute()
            
            # 2. 检查结果
            if not response.data:
                raise ValueError(f"Template '{template_id}' not found in database.")
            
            # 3. 返回 prompt 文本
            return response.data["ai_prompt"]
            
        except Exception as e:
            print(f"Error fetching template: {e}")
            # 如果查库失败，可以用一个保底的 Prompt，防止程序崩溃
            return "Apply a natural daily makeup look."

# 实例化一个管理员，供 ai_painter.py 调用
template_manager = TemplateManager()