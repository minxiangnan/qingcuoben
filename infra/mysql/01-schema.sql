-- 清错本 · MySQL 8.0。请选择一个空数据库后导入。

SET NAMES utf8mb4;

CREATE TABLE IF NOT EXISTS ai_calls (
    id BIGINT NOT NULL AUTO_INCREMENT,
    kind VARCHAR(32) NOT NULL,
    ref VARCHAR(64) NOT NULL,
    model VARCHAR(160) NOT NULL,
    ok BOOL NOT NULL,
    latency_ms INTEGER NOT NULL,
    prompt_tokens INTEGER NOT NULL,
    completion_tokens INTEGER NOT NULL,
    error TEXT NOT NULL,
    created_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    INDEX ix_ai_calls_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS app_settings (
    `key` VARCHAR(64) NOT NULL,
    value JSON NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (`key`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS audit_logs (
    id BIGINT NOT NULL AUTO_INCREMENT,
    user_id BIGINT,
    username VARCHAR(64) NOT NULL,
    action VARCHAR(64) NOT NULL,
    target VARCHAR(128) NOT NULL,
    detail TEXT NOT NULL,
    ip VARCHAR(64) NOT NULL,
    created_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    INDEX ix_audit_logs_created_at (created_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS families (
    id BIGINT NOT NULL AUTO_INCREMENT,
    name VARCHAR(64) NOT NULL,
    parent_pin_hash VARCHAR(100),
    print_with_answers BOOL NOT NULL,
    note VARCHAR(255) NOT NULL,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS jobs (
    id BIGINT NOT NULL AUTO_INCREMENT,
    kind VARCHAR(32) NOT NULL,
    ref VARCHAR(64) NOT NULL,
    payload JSON NOT NULL,
    status VARCHAR(16) NOT NULL,
    attempts INTEGER NOT NULL,
    run_after DATETIME NOT NULL,
    locked_at DATETIME,
    finished_at DATETIME,
    error TEXT NOT NULL,
    created_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    INDEX ix_jobs_pick (status, run_after)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS children (
    id BIGINT NOT NULL AUTO_INCREMENT,
    family_id BIGINT NOT NULL,
    name VARCHAR(32) NOT NULL,
    grade VARCHAR(16) NOT NULL,
    is_active BOOL NOT NULL,
    prefs JSON,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    FOREIGN KEY(family_id) REFERENCES families (id),
    INDEX ix_children_family_id (family_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS school_days (
    family_id BIGINT NOT NULL,
    day DATE NOT NULL,
    school BOOL NOT NULL,
    PRIMARY KEY (family_id, day),
    FOREIGN KEY(family_id) REFERENCES families (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS users (
    id BIGINT NOT NULL AUTO_INCREMENT,
    username VARCHAR(64) NOT NULL,
    password_hash VARCHAR(100) NOT NULL,
    `role` VARCHAR(16) NOT NULL,
    display_name VARCHAR(32) NOT NULL,
    phone VARCHAR(32) NOT NULL,
    family_id BIGINT,
    is_active BOOL NOT NULL,
    token_version INTEGER NOT NULL,
    last_login_at DATETIME,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    UNIQUE (username),
    FOREIGN KEY(family_id) REFERENCES families (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS essays (
    id BIGINT NOT NULL AUTO_INCREMENT,
    child_id BIGINT NOT NULL,
    day DATE NOT NULL,
    title VARCHAR(128) NOT NULL,
    requirement VARCHAR(255) NOT NULL,
    outline_status VARCHAR(16) NOT NULL,
    outline JSON,
    stage VARCHAR(16) NOT NULL,
    batch_id VARCHAR(64) NOT NULL,
    page_count INTEGER NOT NULL,
    pages JSON NOT NULL,
    text TEXT NOT NULL,
    result JSON,
    error VARCHAR(255) NOT NULL,
    graded_at DATETIME,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    FOREIGN KEY(child_id) REFERENCES children (id),
    INDEX ix_essays_batch_id (batch_id),
    INDEX ix_essays_child_id (child_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS papers (
    id VARCHAR(24) NOT NULL,
    child_id BIGINT NOT NULL,
    subject VARCHAR(16) NOT NULL,
    title VARCHAR(128) NOT NULL,
    day DATE NOT NULL,
    status VARCHAR(16) NOT NULL,
    mode VARCHAR(16) NOT NULL,
    per_count INTEGER NOT NULL,
    with_answers BOOL NOT NULL,
    picks JSON NOT NULL,
    gen_status VARCHAR(16) NOT NULL,
    gen_done INTEGER NOT NULL,
    gen_total INTEGER NOT NULL,
    grading BOOL NOT NULL,
    result JSON,
    printed_at DATETIME,
    returned_at DATETIME,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    FOREIGN KEY(child_id) REFERENCES children (id),
    INDEX ix_papers_child_id (child_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS todo_meta (
    child_id BIGINT NOT NULL,
    day DATE NOT NULL,
    published_by VARCHAR(32) NOT NULL,
    published_at DATETIME NOT NULL,
    source_text TEXT NOT NULL,
    due_day DATE,
    PRIMARY KEY (child_id, day),
    FOREIGN KEY(child_id) REFERENCES children (id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS todos (
    id BIGINT NOT NULL AUTO_INCREMENT,
    child_id BIGINT NOT NULL,
    day DATE NOT NULL,
    subject VARCHAR(16) NOT NULL,
    text VARCHAR(255) NOT NULL,
    done BOOL NOT NULL,
    done_at DATETIME,
    sort INTEGER NOT NULL,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    FOREIGN KEY(child_id) REFERENCES children (id),
    INDEX ix_todos_child_day (child_id, day)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS homeworks (
    id BIGINT NOT NULL AUTO_INCREMENT,
    child_id BIGINT NOT NULL,
    day DATE NOT NULL,
    kind VARCHAR(16) NOT NULL,
    paper_id VARCHAR(24),
    batch_id VARCHAR(64) NOT NULL,
    client_id VARCHAR(64) NOT NULL,
    page_no INTEGER NOT NULL,
    original_key VARCHAR(255) NOT NULL,
    image_key VARCHAR(255) NOT NULL,
    thumb_key VARCHAR(255) NOT NULL,
    width INTEGER NOT NULL,
    height INTEGER NOT NULL,
    stage VARCHAR(16) NOT NULL,
    error VARCHAR(255) NOT NULL,
    unreadable BOOL NOT NULL,
    recognized_subject VARCHAR(16) NOT NULL,
    recognized_title VARCHAR(128) NOT NULL,
    graded_at DATETIME,
    superseded_by BIGINT,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    CONSTRAINT uq_hw_client UNIQUE (child_id, client_id),
    FOREIGN KEY(child_id) REFERENCES children (id),
    FOREIGN KEY(paper_id) REFERENCES papers (id),
    INDEX ix_hw_child_day (child_id, day)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS questions (
    id BIGINT NOT NULL AUTO_INCREMENT,
    homework_id BIGINT NOT NULL,
    idx INTEGER NOT NULL,
    label VARCHAR(16) NOT NULL,
    rect_x FLOAT NOT NULL,
    rect_y FLOAT NOT NULL,
    rect_w FLOAT NOT NULL,
    rect_h FLOAT NOT NULL,
    status VARCHAR(8) NOT NULL,
    ai_status VARCHAR(8) NOT NULL,
    subject VARCHAR(16) NOT NULL,
    stem TEXT NOT NULL,
    mine TEXT NOT NULL,
    `right` TEXT NOT NULL,
    cause TEXT NOT NULL,
    steps JSON NOT NULL,
    answer TEXT NOT NULL,
    knowledge_point VARCHAR(128) NOT NULL,
    cause_type VARCHAR(32) NOT NULL,
    doubt_reason VARCHAR(255) NOT NULL,
    skip_note VARCHAR(255) NOT NULL,
    crop_key VARCHAR(255) NOT NULL,
    figure_key VARCHAR(255) NOT NULL,
    figure_rect JSON,
    figure_ai_key VARCHAR(255) NOT NULL,
    figure_ai_status VARCHAR(16) NOT NULL,
    overridden BOOL NOT NULL,
    explain_pending BOOL NOT NULL,
    cross_page BOOL NOT NULL,
    fixed BOOL NOT NULL,
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    FOREIGN KEY(homework_id) REFERENCES homeworks (id) ON DELETE CASCADE,
    INDEX ix_questions_homework_id (homework_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;

CREATE TABLE IF NOT EXISTS mistakes (
    id BIGINT NOT NULL AUTO_INCREMENT,
    question_id BIGINT NOT NULL,
    child_id BIGINT NOT NULL,
    day DATE NOT NULL,
    subject VARCHAR(16) NOT NULL,
    cause_type VARCHAR(32) NOT NULL,
    state VARCHAR(16) NOT NULL,
    log JSON NOT NULL,
    mastered_at DATETIME,
    source VARCHAR(16) NOT NULL,
    origin_mistake_id BIGINT,
    paper_id VARCHAR(24),
    created_at DATETIME NOT NULL,
    updated_at DATETIME NOT NULL,
    PRIMARY KEY (id),
    UNIQUE (question_id),
    FOREIGN KEY(question_id) REFERENCES questions (id) ON DELETE CASCADE,
    FOREIGN KEY(child_id) REFERENCES children (id),
    INDEX ix_mistake_child_state (child_id, state)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci;
