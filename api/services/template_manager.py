'''
Resolves a template_id into the Gemini prompt stored on that row.
'''
from api.core.database import supabase_admin as supabase

class TemplateManager:
    """
    Prompt and template lookups.
    """
    
    def get_prompt_by_id(self, template_id: str) -> str:
        """
        Fetch the prompt for one template id.
        """
        try:
            # .single() is deliberate: a missing row should raise here
            # rather than return an empty list that reads as "no prompt".
            response = supabase.table("templates")\
                .select("ai_prompt")\
                .eq("id", template_id)\
                .single()\
                .execute()
            

            if not response.data:
                raise ValueError(f"Template '{template_id}' not found in database.")
            

            return response.data["ai_prompt"]
            
        except Exception as e:
            print(f"Error fetching template: {e}")
            # Fall back to a generic prompt rather than failing the whole
            # generation on a lookup error.
            return "Apply a natural daily makeup look."

# Module-level singleton, imported by ai_painter.
template_manager = TemplateManager()