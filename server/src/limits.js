'use strict';
// Пределы того, что вводят люди. Без них одно имя в сто тысяч знаков расходится по всем клиентам
const NAME_MAX = 100, TAG_MAX = 60, PASSWORD_MIN = 6;
const over = (v, max) => typeof v === 'string' && v.trim().length > max;
// Текст ошибки, если имя (название) или тег длиннее предела, иначе null
const nameError = (name, tag) => (over(name, NAME_MAX) ? `Имя и название — не длиннее ${NAME_MAX} знаков`
  : over(tag, TAG_MAX) ? `Тег — не длиннее ${TAG_MAX} знаков` : null);

module.exports = { nameError, PASSWORD_MIN };
