-- Сообщение, которое сервер получателя не принял: остаётся у отправителя с причиной отказа (federation.js, recvReject)
ALTER TABLE messages ADD COLUMN IF NOT EXISTS undelivered TEXT;
