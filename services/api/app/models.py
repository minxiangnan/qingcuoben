"""清错本数据模型。"""
from datetime import date, datetime

from sqlalchemy import (
    JSON,
    BigInteger,
    Boolean,
    Date,
    DateTime,
    Float,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
)
from sqlalchemy.orm import Mapped, mapped_column, relationship

from .db import Base, now

# ---- 枚举(以字符串存库,便于迁移与排查) ----
ROLE_ADMIN = "admin"
ROLE_PARENT = "parent"

SUBJECTS = ["数学", "语文", "英语", "科学", "道法", "其他"]
GRADES = ["一年级", "二年级", "三年级", "四年级", "五年级", "六年级", "七年级", "八年级", "九年级", "高中"]
CAUSE_TYPES = ["计算粗心", "审题漏条件/漏单位", "概念/公式未掌握", "字词/单词拼写错", "步骤跳步不规范"]

# 作业照片批改阶段
STAGE_UP, STAGE_GRADE, STAGE_DONE, STAGE_FAIL = "up", "grade", "done", "fail"
# 题目判定
Q_OK, Q_BAD, Q_DOUBT, Q_SKIP = "ok", "bad", "doubt", "skip"
# 错题状态
M_TODO, M_PRACTICING, M_MASTERED, M_REMOVED = "todo", "practicing", "mastered", "removed"
# 练习卷状态
# 练习卷:compose 刚出好、孩子还没点“确定”(不进列表,不确定就不要了)/ printed 待回传(点了“确定”就是,打不打印没法知道)/ returned 已回传。
# draft 是以前的“待打印”,不再产生;留下来的旧卷子端上当待回传显示,也能直接回传批改
P_COMPOSE, P_DRAFT, P_PRINTED, P_RETURNED = "compose", "draft", "printed", "returned"


class TimestampMixin:
    created_at: Mapped[datetime] = mapped_column(DateTime, default=now, nullable=False)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=now, onupdate=now, nullable=False)


class Family(TimestampMixin, Base):
    __tablename__ = "families"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    name: Mapped[str] = mapped_column(String(64), default="")
    parent_pin_hash: Mapped[str | None] = mapped_column(String(100), nullable=True)
    print_with_answers: Mapped[bool] = mapped_column(Boolean, default=False)
    note: Mapped[str] = mapped_column(String(255), default="")

    members: Mapped[list["User"]] = relationship(back_populates="family")
    children: Mapped[list["Child"]] = relationship(back_populates="family", order_by="Child.id")


class User(TimestampMixin, Base):
    __tablename__ = "users"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    username: Mapped[str] = mapped_column(String(64), unique=True, nullable=False)
    password_hash: Mapped[str] = mapped_column(String(100), nullable=False)
    role: Mapped[str] = mapped_column(String(16), default=ROLE_PARENT, nullable=False)
    display_name: Mapped[str] = mapped_column(String(32), default="家长")
    phone: Mapped[str] = mapped_column(String(32), default="")
    family_id: Mapped[int | None] = mapped_column(ForeignKey("families.id"), nullable=True)
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    token_version: Mapped[int] = mapped_column(Integer, default=0)
    last_login_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)

    family: Mapped[Family | None] = relationship(back_populates="members")


class Child(TimestampMixin, Base):
    __tablename__ = "children"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), nullable=False, index=True)
    name: Mapped[str] = mapped_column(String(32), nullable=False)
    grade: Mapped[str] = mapped_column(String(16), default="三年级")
    is_active: Mapped[bool] = mapped_column(Boolean, default=True)
    prefs: Mapped[dict | None] = mapped_column(JSON, nullable=True)  # 端上的使用偏好(拍照远近、取景模式),跟着孩子走

    family: Mapped[Family] = relationship(back_populates="children")


class Todo(TimestampMixin, Base):
    """今日作业:家长布置,孩子只读并勾选完成。"""

    __tablename__ = "todos"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    child_id: Mapped[int] = mapped_column(ForeignKey("children.id"), nullable=False)
    day: Mapped[date] = mapped_column(Date, nullable=False)
    subject: Mapped[str] = mapped_column(String(16), nullable=False)
    text: Mapped[str] = mapped_column(String(255), nullable=False)
    done: Mapped[bool] = mapped_column(Boolean, default=False)
    done_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    sort: Mapped[int] = mapped_column(Integer, default=0)

    __table_args__ = (Index("ix_todos_child_day", "child_id", "day"),)


class TodoMeta(Base):
    __tablename__ = "todo_meta"
    child_id: Mapped[int] = mapped_column(ForeignKey("children.id"), primary_key=True)
    day: Mapped[date] = mapped_column(Date, primary_key=True)
    published_by: Mapped[str] = mapped_column(String(32), default="")
    published_at: Mapped[datetime] = mapped_column(DateTime, default=now)
    source_text: Mapped[str] = mapped_column(Text, default="")
    # 哪天交:默认是布置日之后的第一个上学日(周五布置的周一交,放假前布置的开学交);
    # 交之前的每一天,孩子的“今日作业”里都会显示这份清单
    due_day: Mapped[date | None] = mapped_column(Date, nullable=True)


class SchoolDay(Base):
    """家长在“上学日历”里改过的日子(和国家放假安排不一样的才存):学校运动会放假、补课上学等。"""

    __tablename__ = "school_days"
    family_id: Mapped[int] = mapped_column(ForeignKey("families.id"), primary_key=True)
    day: Mapped[date] = mapped_column(Date, primary_key=True)
    school: Mapped[bool] = mapped_column(Boolean, nullable=False)


class Essay(TimestampMixin, Base):
    """作文:写之前列提纲(outline),写完拍照批改(pages → result)。同一题目改好再交是一条新的,结果里比较上一次。"""

    __tablename__ = "essays"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    child_id: Mapped[int] = mapped_column(ForeignKey("children.id"), nullable=False, index=True)
    day: Mapped[date] = mapped_column(Date, nullable=False)
    title: Mapped[str] = mapped_column(String(128), default="")
    requirement: Mapped[str] = mapped_column(String(255), default="")  # 体裁、字数等要求
    outline_status: Mapped[str] = mapped_column(String(16), default="")  # "" 没列提纲 / running / done / fail
    outline: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    stage: Mapped[str] = mapped_column(String(16), default="plan")  # plan 还没交 / up 上传中 / grade 批改中 / done / fail
    batch_id: Mapped[str] = mapped_column(String(64), default="", index=True)
    page_count: Mapped[int] = mapped_column(Integer, default=0)
    pages: Mapped[list] = mapped_column(JSON, default=list)  # [{no, clientId, key, thumb, w, h}]
    text: Mapped[str] = mapped_column(Text, default="")  # 识别出的全文
    result: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    error: Mapped[str] = mapped_column(String(255), default="")
    graded_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)


class Homework(TimestampMixin, Base):
    """一张照片 = 一条批改记录(一页纸或一份试卷)。kind=paper 时为练习卷回传页。"""

    __tablename__ = "homeworks"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    child_id: Mapped[int] = mapped_column(ForeignKey("children.id"), nullable=False)
    day: Mapped[date] = mapped_column(Date, nullable=False)
    kind: Mapped[str] = mapped_column(String(16), default="homework")  # homework / paper
    paper_id: Mapped[str | None] = mapped_column(ForeignKey("papers.id"), nullable=True)
    batch_id: Mapped[str] = mapped_column(String(64), default="")
    client_id: Mapped[str] = mapped_column(String(64), default="")  # 端侧去重
    page_no: Mapped[int] = mapped_column(Integer, default=1)
    original_key: Mapped[str] = mapped_column(String(255), default="")
    image_key: Mapped[str] = mapped_column(String(255), default="")
    thumb_key: Mapped[str] = mapped_column(String(255), default="")
    width: Mapped[int] = mapped_column(Integer, default=0)
    height: Mapped[int] = mapped_column(Integer, default=0)
    stage: Mapped[str] = mapped_column(String(16), default=STAGE_GRADE)
    error: Mapped[str] = mapped_column(String(255), default="")
    unreadable: Mapped[bool] = mapped_column(Boolean, default=False)
    recognized_subject: Mapped[str] = mapped_column(String(16), default="")
    recognized_title: Mapped[str] = mapped_column(String(128), default="")
    graded_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    # 孩子订正后又拍了同一页:旧的这页被新页替代,当天列表和统计里不再算它(记录保留,错题还指向它)
    superseded_by: Mapped[int | None] = mapped_column(BigInteger, nullable=True)

    questions: Mapped[list["Question"]] = relationship(
        back_populates="homework", order_by="Question.idx", cascade="all, delete-orphan"
    )

    __table_args__ = (
        Index("ix_hw_child_day", "child_id", "day"),
        UniqueConstraint("child_id", "client_id", name="uq_hw_client"),
    )


class Question(TimestampMixin, Base):
    __tablename__ = "questions"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    homework_id: Mapped[int] = mapped_column(ForeignKey("homeworks.id", ondelete="CASCADE"), nullable=False, index=True)
    idx: Mapped[int] = mapped_column(Integer, default=0)
    label: Mapped[str] = mapped_column(String(16), default="")  # 题号文字,如 "2" "(3)"
    rect_x: Mapped[float] = mapped_column(Float, default=0)
    rect_y: Mapped[float] = mapped_column(Float, default=0)
    rect_w: Mapped[float] = mapped_column(Float, default=0)
    rect_h: Mapped[float] = mapped_column(Float, default=0)
    status: Mapped[str] = mapped_column(String(8), default=Q_OK)
    ai_status: Mapped[str] = mapped_column(String(8), default=Q_OK)  # AI 原判,用于统计改判率
    subject: Mapped[str] = mapped_column(String(16), default="")
    stem: Mapped[str] = mapped_column(Text, default="")
    mine: Mapped[str] = mapped_column(Text, default="")
    right: Mapped[str] = mapped_column(Text, default="")
    cause: Mapped[str] = mapped_column(Text, default="")
    steps: Mapped[list] = mapped_column(JSON, default=list)
    answer: Mapped[str] = mapped_column(Text, default="")
    knowledge_point: Mapped[str] = mapped_column(String(128), default="")
    cause_type: Mapped[str] = mapped_column(String(32), default="")
    doubt_reason: Mapped[str] = mapped_column(String(255), default="")
    skip_note: Mapped[str] = mapped_column(String(255), default="")
    crop_key: Mapped[str] = mapped_column(String(255), default="")
    # 题目里的图(示意图、几何图、统计图、表格图等)单独截出来,“整理后的题目”里和文字一起显示
    figure_key: Mapped[str] = mapped_column(String(255), default="")
    # 题图在整页上的位置 [x, y, w, h](0~1),以后要重新截(比如换更清楚的截法)就不用再找
    figure_rect: Mapped[list | None] = mapped_column(JSON, nullable=True)
    # 题图的 AI 清晰版(设置里打开“题图 AI 清晰版”才做):生图模型画清楚,核对和原图一致才用
    figure_ai_key: Mapped[str] = mapped_column(String(255), default="")
    figure_ai_status: Mapped[str] = mapped_column(String(16), default="")  # "" / wait / done / rejected(和原图对不上) / fail
    overridden: Mapped[bool] = mapped_column(Boolean, default=False)
    explain_pending: Mapped[bool] = mapped_column(Boolean, default=False)
    cross_page: Mapped[bool] = mapped_column(Boolean, default=False)  # 连拍时结合了上一页/下一页才判出来的题
    fixed: Mapped[bool] = mapped_column(Boolean, default=False)  # 订正后重拍:上次这题错了,这次改对了

    homework: Mapped[Homework] = relationship(back_populates="questions")


class Mistake(TimestampMixin, Base):
    __tablename__ = "mistakes"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    question_id: Mapped[int] = mapped_column(ForeignKey("questions.id", ondelete="CASCADE"), unique=True)
    child_id: Mapped[int] = mapped_column(ForeignKey("children.id"), nullable=False)
    day: Mapped[date] = mapped_column(Date, nullable=False)
    subject: Mapped[str] = mapped_column(String(16), default="")
    cause_type: Mapped[str] = mapped_column(String(32), default="")
    state: Mapped[str] = mapped_column(String(16), default=M_TODO)
    log: Mapped[list] = mapped_column(JSON, default=list)  # [{d, t}]
    mastered_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    # 来源:homework 作业里做错的;photo 错题集里拍照框题录入的;variant 巩固卷里做错的变式题(是哪道原错题的变式、哪张卷子),要醒目标出来
    source: Mapped[str] = mapped_column(String(16), default="homework")
    origin_mistake_id: Mapped[int | None] = mapped_column(BigInteger, nullable=True)
    paper_id: Mapped[str | None] = mapped_column(String(24), nullable=True)

    question: Mapped[Question] = relationship()

    __table_args__ = (Index("ix_mistake_child_state", "child_id", "state"),)


class Paper(TimestampMixin, Base):
    """练习卷。id 即批次码,如 P-0612-A3。"""

    __tablename__ = "papers"
    id: Mapped[str] = mapped_column(String(24), primary_key=True)
    child_id: Mapped[int] = mapped_column(ForeignKey("children.id"), nullable=False, index=True)
    subject: Mapped[str] = mapped_column(String(16), default="")
    title: Mapped[str] = mapped_column(String(128), default="")
    day: Mapped[date] = mapped_column(Date, nullable=False)
    status: Mapped[str] = mapped_column(String(16), default=P_DRAFT)
    mode: Mapped[str] = mapped_column(String(16), default="variant")  # variant / orig
    per_count: Mapped[int] = mapped_column(Integer, default=2)
    with_answers: Mapped[bool] = mapped_column(Boolean, default=False)
    # [{mistakeId, includeOriginal, variants:[{text, answer}], pool:[{text, answer}]}]
    picks: Mapped[list] = mapped_column(JSON, default=list)
    gen_status: Mapped[str] = mapped_column(String(16), default="ready")  # generating / ready / failed
    gen_done: Mapped[int] = mapped_column(Integer, default=0)
    gen_total: Mapped[int] = mapped_column(Integer, default=0)
    grading: Mapped[bool] = mapped_column(Boolean, default=False)
    # {items:[{no, mistakeId, ok, mine}], failedMistakeIds:[], passedMistakeIds:[]}
    result: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    printed_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    returned_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)


class Job(Base):
    """基于 MySQL 的任务队列(SELECT ... FOR UPDATE SKIP LOCKED)。"""

    __tablename__ = "jobs"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    kind: Mapped[str] = mapped_column(String(32), nullable=False)
    ref: Mapped[str] = mapped_column(String(64), default="")
    payload: Mapped[dict] = mapped_column(JSON, default=dict)
    status: Mapped[str] = mapped_column(String(16), default="queued")  # queued/running/done/failed
    attempts: Mapped[int] = mapped_column(Integer, default=0)
    run_after: Mapped[datetime] = mapped_column(DateTime, default=now)
    locked_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    finished_at: Mapped[datetime | None] = mapped_column(DateTime, nullable=True)
    error: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=now)

    __table_args__ = (Index("ix_jobs_pick", "status", "run_after"),)


class AiCall(Base):
    __tablename__ = "ai_calls"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    kind: Mapped[str] = mapped_column(String(32), default="")
    ref: Mapped[str] = mapped_column(String(64), default="")
    model: Mapped[str] = mapped_column(String(160), default="")
    ok: Mapped[bool] = mapped_column(Boolean, default=True)
    latency_ms: Mapped[int] = mapped_column(Integer, default=0)
    prompt_tokens: Mapped[int] = mapped_column(Integer, default=0)
    completion_tokens: Mapped[int] = mapped_column(Integer, default=0)
    error: Mapped[str] = mapped_column(Text, default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=now, index=True)


class AppSetting(Base):
    """全局设置(键值)。目前只有批改用的模型和推理强度。"""

    __tablename__ = "app_settings"
    key: Mapped[str] = mapped_column(String(64), primary_key=True)
    value: Mapped[dict] = mapped_column(JSON, default=dict)
    updated_at: Mapped[datetime] = mapped_column(DateTime, default=now)


class AuditLog(Base):
    __tablename__ = "audit_logs"
    id: Mapped[int] = mapped_column(BigInteger, primary_key=True, autoincrement=True)
    user_id: Mapped[int | None] = mapped_column(BigInteger, nullable=True)
    username: Mapped[str] = mapped_column(String(64), default="")
    action: Mapped[str] = mapped_column(String(64), default="")
    target: Mapped[str] = mapped_column(String(128), default="")
    detail: Mapped[str] = mapped_column(Text, default="")
    ip: Mapped[str] = mapped_column(String(64), default="")
    created_at: Mapped[datetime] = mapped_column(DateTime, default=now, index=True)
