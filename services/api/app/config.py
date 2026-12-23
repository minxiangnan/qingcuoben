"""运行配置：全部来自环境变量（或本地 .env），不在代码里写密钥。"""
from functools import lru_cache

from pydantic import Field, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore", hide_input_in_errors=True, str_strip_whitespace=True)

    app_name: str = "清错本"
    env: str = "dev"  # dev / prod
    log_level: str = "INFO"

    # 数据库(MySQL 8.0)
    database_url: str = Field(min_length=1)

    # 对象存储(RustFS,S3 兼容)
    s3_endpoint: str = Field(min_length=1)
    s3_access_key: str = Field(min_length=1)
    s3_secret_key: str = Field(min_length=1)
    s3_bucket: str = "qingcuoben"
    s3_region: str = "us-east-1"

    # 鉴权
    jwt_secret: str = Field(min_length=32)
    jwt_expire_days: int = 180
    file_sign_secret: str = Field(min_length=32)
    file_url_ttl_seconds: int = 7 * 24 * 3600

    # 大模型(OpenAI 兼容接口)
    llm_base_url: str = ""
    llm_api_key: str = ""
    image_model: str = ""
    llm_model: str = ""
    llm_fallback_model: str = ""
    model_config_key: str = Field(pattern=r"^[0-9a-fA-F]{64}$")
    # 第二个接口(MiniMax,同样是 OpenAI 兼容):配了密钥,后台的模型列表里才会出现它的模型
    minimax_base_url: str = "https://api.minimaxi.com/v1"
    minimax_api_key: str = ""
    llm_timeout_seconds: int = 300  # 一次模型调用最长多久(流式,题多的页要两三分钟)

    # 任务
    worker_concurrency: int = 4
    job_max_attempts: int = 3

    # 初始化管理员(仅首次启动且库中无管理员时创建)
    bootstrap_admin_username: str = "admin"
    bootstrap_admin_password: str = ""

    cors_origins: str = ""

    @model_validator(mode="after")
    def validate_secrets(self):
        if len({self.jwt_secret, self.file_sign_secret, self.model_config_key}) != 3:
            raise ValueError("请为登录、文件签名和模型配置分别生成独立密钥")
        if self.bootstrap_admin_password and not 8 <= len(self.bootstrap_admin_password.encode()) <= 72:
            raise ValueError("初始管理员密码长度要求 8 至 72 字节")
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()
