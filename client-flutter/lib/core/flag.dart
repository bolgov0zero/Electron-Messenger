/// Признак из ответа сервера: SQLite отдаёт 1 и 0, Postgres и JSON — true и false.
bool flag(Object? value) => value == true || value == 1;
