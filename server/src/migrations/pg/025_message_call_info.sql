-- Пометка сообщения о звонке (callnote.js): вид звонка, чем кончился и сколько длился (JSON)
ALTER TABLE messages ADD COLUMN IF NOT EXISTS call_info TEXT;
