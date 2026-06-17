'''Request authentication.

Every /api/* call arrives with a Supabase-issued JWT in the Authorization
header. This module verifies that token locally rather than asking Supabase
whether it is good.

Three decisions worth knowing:

  Verification is local. PyJWKClient fetches Supabase's public keys once from
  the JWKS endpoint and caches them; every request after that is a signature
  check inside this process, with no round trip.

  The key is chosen by the token's own `kid` header, so a key rotation on
  Supabase's side needs no deploy here. The first token referencing a new key
  causes it to be fetched.

  Both ES256 and RS256 are accepted, because tokens signed with each have been
  issued to this project.

The client never sends a user id. The id on UserPayload comes out of the
verified token, so a caller cannot become another user by editing a request
body.
'''

import jwt
from jwt import PyJWKClient
from fastapi import HTTPException, Security
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from pydantic import BaseModel
from api.core.config import settings

class UserPayload(BaseModel):
    id: str
    email: str | None = None

security = HTTPBearer(auto_error=False)

# 1. 构造 JWKS 地址 (这是公钥的自动下载地址)
# 格式通常是: https://<project>.supabase.co/auth/v1/.well-known/jwks.json
JWKS_URL = f"{settings.SUPABASE_URL}/auth/v1/.well-known/jwks.json"

# 2. 初始化客户端 (它会自动缓存公钥，不会每次都去下载，性能没问题)
jwks_client = PyJWKClient(JWKS_URL)

def get_current_user(
    credentials: HTTPAuthorizationCredentials | None = Security(security),
) -> UserPayload:
    # Explicit auth-failure logging (added 2026-06-17): every 401 prints a
    # greppable `[Auth] 401 reason=…` line so the cause is visible in Cloud
    # Run logs (PYTHONUNBUFFERED=1 in the Dockerfile flushes print). A
    # MISSING Authorization header used to be rejected by
    # HTTPBearer(auto_error=True) BEFORE this function ran — a silent 401
    # with no reason. That was exactly the 2026-06-17 onboarding
    # "apiException" storm: the client fired authenticated calls before
    # signInAnonymously had established a session, so no bearer token was
    # sent. auto_error=False lets us catch + log that case here too.
    if credentials is None or not credentials.credentials:
        print("[Auth] 401 reason=missing_token (no/empty Authorization header)")
        raise HTTPException(status_code=401, detail="Not authenticated")

    token = credentials.credentials
    token_head = token[:10]

    try:
        # --- 核心变化：自动拿锁匙开锁 ---
        
        # 1. 告诉客户端：根据 Token 头部的 Key ID (kid) 去找对应的公钥
        signing_key = jwks_client.get_signing_key_from_jwt(token)

        # 2. 使用拿到的公钥 (signing_key.key) 进行验证
        payload = jwt.decode(
            token,
            signing_key.key,
            algorithms=["ES256", "RS256"],
            audience="authenticated",
            options={"verify_aud": True}
        )

        user_id = payload.get("sub")
        if not user_id:
            print(f"[Auth] 401 reason=missing_sub token={token_head}…")
            raise HTTPException(status_code=401, detail="Token missing sub")

        return UserPayload(id=user_id, email=payload.get("email"))

    except jwt.ExpiredSignatureError as e:
        print(f"[Auth] 401 reason=expired token={token_head}… err={e}")
        raise HTTPException(status_code=401, detail="Invalid Authentication")
    except jwt.PyJWTError as e:
        # Covers signature / format / audience errors AND a rotated or
        # unknown `kid` (PyJWKClientError subclasses PyJWTError, so a
        # JWKS-lookup miss lands here too). The type name disambiguates.
        print(
            f"[Auth] 401 reason=jwt_invalid token={token_head}… "
            f"err={type(e).__name__}: {e}"
        )
        raise HTTPException(status_code=401, detail="Invalid Authentication")