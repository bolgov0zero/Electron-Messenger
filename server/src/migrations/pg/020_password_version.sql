-- Версия пароля: растёт при смене, токены со старой закрываются. pw_keep — хеш токена, с которым человек сменил пароль сам
ALTER TABLE users ADD COLUMN IF NOT EXISTS pw_version INTEGER DEFAULT 0;
ALTER TABLE users ADD COLUMN IF NOT EXISTS pw_keep TEXT;
