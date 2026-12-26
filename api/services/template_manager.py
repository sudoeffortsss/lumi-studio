"""Resolves a template_id into the prompt stored on that row."""

from api.core.database import supabase_admin as supabase


class TemplateManager:
    def get_prompt_by_id(self, template_id: str) -> str:
        """The look's own prompt. Raises when it cannot be read, so the user can try
        again. A look made from some other prompt would be the wrong look, and it
        would be paid for."""
        template = (
            supabase.table("templates")
            .select("ai_prompt")
            .eq("id", template_id)
            .single()
            .execute()
        ).data
        if not template["ai_prompt"]:
            raise ValueError(f"template {template_id} has no prompt")
        return template["ai_prompt"]


# Module-level singleton, imported by ai_painter.
template_manager = TemplateManager()
