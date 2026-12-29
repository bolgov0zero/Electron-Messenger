-- «GIF через сервер» (см. gif.js): сколько запросов прошло и сколько отдано приложениям, по дням
CREATE TABLE IF NOT EXISTS gif_stats (
    day      TEXT PRIMARY KEY,
    requests BIGINT NOT NULL DEFAULT 0,
    bytes    BIGINT NOT NULL DEFAULT 0
  );
