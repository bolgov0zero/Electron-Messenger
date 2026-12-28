-- Боты удалённых вебхуков больше не участники чатов; их сообщения и учётные записи остаются
DELETE FROM chat_members WHERE user_id IN (SELECT id FROM users WHERE is_bot = 1 AND substr(username, 1, 4) = 'bot_' AND id NOT IN (SELECT user_id FROM webhooks));
