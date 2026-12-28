-- Раздача обновлений приложения (см. updates.js): загруженные с GitHub версии и счётчик скачиваний.
-- Сами установщики лежат в папке updates рядом с данными, здесь — подписанное описание релиза и подпись.
CREATE TABLE IF NOT EXISTS client_versions (
    version     TEXT PRIMARY KEY,
    channel     TEXT NOT NULL,
    released_at BIGINT,
    notes       TEXT,
    manifest    TEXT NOT NULL,
    signature   TEXT NOT NULL,
    added_at    BIGINT NOT NULL,
    added_by    TEXT
  );
CREATE TABLE IF NOT EXISTS client_downloads (
    version  TEXT NOT NULL,
    platform TEXT NOT NULL,
    day      TEXT NOT NULL,
    n        BIGINT NOT NULL DEFAULT 0,
    PRIMARY KEY (version, platform, day)
  );
