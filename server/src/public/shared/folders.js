// Папки чатов для клиента Electron и веб-клиента (одна копия на оба: client/src и server/src/public/shared правятся вместе).
// Папки личные, лежат на сервере и общие для всех устройств человека. Панель папок стоит в баре слева от списка,
// чат добавляется в папку из его меню, управление — в «Настройки → Папки и пространства». Нужны глобальные S, api, esc, openModal,
// closeModal, showConfirm, showActionToast, renderChatList, placeCtxMenu.
const FOLDER_COLORS = ['#3390ec', '#8e6cf0', '#30b46c', '#f0a030', '#ec5b8f', '#2fb8c4', '#e8604c', '#8a97a8'];
// Значки папок залитые, 24×24: знаки CupertinoIcons (MIT, © 2016 Vladimir Kharlampidi), чего в наборе нет — свои.
// Тот же набор — в m/js/icons.js (B.FI) и в настольном клиенте (client-flutter/lib/ui/design/filled.dart).
const FOLDER_ICONS = {
  folder: '<path style="fill:currentColor;stroke:none" d="M20.05 4.85Q23.07 4.85 23.07 7.82L23.07 8.54L0.93 8.54L0.93 5.97Q0.93 3.04 3.59 3.04L6.46 3.04Q7.68 3.04 8.54 3.77L9.12 4.26Q9.84 4.85 10.65 4.85L20.05 4.85ZM3.95 20.95Q0.93 20.95 0.93 17.94L0.93 9.84L23.07 9.84L23.07 17.94Q23.07 20.95 20.32 20.95L3.95 20.95Z"/>',
  briefcase: '<path style="fill:currentColor;stroke:none" d="M7.64 5.18L7.64 6.06L16.36 6.06L16.36 5.18Q16.36 3.93 15.11 3.93L8.89 3.93Q7.64 3.93 7.64 5.18ZM22.95 8.98L22.95 11.54L1.05 11.54L1.05 8.98Q1.05 6.06 4.02 6.06L6.11 6.06L6.11 5.27Q6.11 2.49 8.94 2.49L15.11 2.49Q17.89 2.49 17.89 5.27L17.89 6.06L19.98 6.06Q22.95 6.06 22.95 8.98ZM4.02 21.51Q1.05 21.51 1.05 18.59L1.05 12.88L7.96 12.88L7.96 13.48Q7.96 14.78 9.26 14.78L14.69 14.78Q15.99 14.78 15.99 13.48L15.99 12.88L22.95 12.88L22.95 18.59Q22.95 21.51 19.98 21.51L4.02 21.51Z"/>',
  star: '<path style="fill:currentColor;stroke:none" d="M5.34 22Q4.79 21.55 5.11 20.5L7.16 14.46L1.93 10.68Q0.97 10.04 1.25 9.32Q1.47 8.64 2.61 8.64L8.98 8.68L10.93 2.59Q11.3 1.5 12.02 1.5Q12.75 1.5 13.11 2.59L15.07 8.68L21.43 8.64Q22.57 8.64 22.8 9.32Q23.03 10.09 22.12 10.68L16.89 14.46L18.93 20.5Q19.25 21.55 18.71 22Q18.07 22.5 17.16 21.78L12.02 18L6.88 21.78Q5.98 22.5 5.34 22Z"/>',
  heart: '<path style="fill:currentColor;stroke:none" d="M12 21.97Q11.7 21.97 11.19 21.67Q6.48 18.78 3.85 15.39Q1.22 12 1.22 8.61Q1.22 5.72 2.99 3.87Q4.76 2.03 7.39 2.03Q10.38 2.03 12 5.06Q13.62 2.03 16.61 2.03Q19.24 2.03 21.01 3.87Q22.78 5.72 22.78 8.61Q22.78 12 20.13 15.34Q17.47 18.68 12.76 21.67Q12.35 21.97 12 21.97Z"/>',
  home: '<path style="fill:currentColor;stroke:none" d="M1.55 11.92Q1.55 11.58 1.8 11.33L10.94 3.03Q11.4 2.61 11.98 2.61Q12.65 2.61 13.06 3.03L16.61 6.28L16.61 3.24Q16.61 2.61 17.28 2.61L18.45 2.61Q19.07 2.61 19.07 3.24L19.07 8.54L22.16 11.33Q22.45 11.62 22.45 11.92Q22.45 12.21 22.22 12.42Q21.99 12.63 21.66 12.63Q21.32 12.63 21.03 12.33L12.31 4.37Q12.15 4.24 11.98 4.24Q11.81 4.24 11.69 4.37L2.97 12.33Q2.68 12.63 2.3 12.63Q1.55 12.63 1.55 11.92ZM4.09 19.43L4.09 12.92L11.69 6.08Q11.94 5.91 11.98 5.91Q12.15 5.91 12.27 6.03L19.86 12.88L19.86 19.43Q19.86 21.39 17.86 21.39L14.27 21.39L14.27 15.05Q14.27 14.38 13.56 14.38L10.44 14.38Q9.73 14.38 9.73 15.05L9.73 21.39L6.14 21.39Q5.18 21.39 4.64 20.87Q4.09 20.34 4.09 19.43Z"/>',
  code: '<path style="fill:currentColor;stroke:none" d="M9.88 19.86Q9.24 19.66 9.44 19.01L13.63 4.62Q13.83 4.02 14.44 4.14Q15.08 4.34 14.88 4.99L10.69 19.38Q10.49 19.98 9.88 19.86ZM16.86 17.28Q16.37 17.76 15.93 17.28Q15.49 16.8 16.01 16.35L20.85 12L16.01 7.61Q15.49 7.16 15.93 6.68Q16.37 6.2 16.86 6.68L22.14 11.48Q22.38 11.68 22.38 12Q22.38 12.32 22.14 12.52L16.86 17.28ZM7.46 17.28L2.18 12.52Q1.62 11.96 2.18 11.48L7.46 6.68Q7.95 6.2 8.39 6.68Q8.84 7.16 8.31 7.61L3.51 12L8.31 16.35Q8.84 16.8 8.39 17.28Q7.95 17.76 7.46 17.28Z"/>',
  users: '<path style="fill:currentColor;stroke:none" d="M18.91 10.67Q17.88 11.77 16.5 11.77Q15.12 11.77 14.09 10.67Q13.06 9.57 13.06 7.96Q13.06 6.4 14.09 5.32Q15.12 4.24 16.5 4.24Q17.88 4.24 18.91 5.32Q19.95 6.4 19.95 7.96Q19.95 9.57 18.91 10.67ZM8.69 10.99Q7.82 11.95 6.58 11.95Q5.34 11.95 4.44 10.99Q3.55 10.02 3.55 8.65Q3.55 7.27 4.44 6.35Q5.34 5.43 6.58 5.43Q7.82 5.43 8.69 6.35Q9.57 7.27 9.57 8.65Q9.57 10.02 8.69 10.99ZM1.76 19.76Q0.24 19.76 0.24 18.57Q0.24 16.64 2.03 14.96Q3.82 13.29 6.58 13.29Q8.74 13.29 10.39 14.39Q8.97 15.49 8.3 17.14Q7.64 18.8 8.32 19.76L1.76 19.76ZM11.08 19.76Q9.24 19.76 9.24 18.62Q9.24 16.78 11.31 15.05Q13.38 13.33 16.5 13.33Q19.63 13.33 21.69 15.05Q23.76 16.78 23.76 18.62Q23.76 19.76 21.92 19.76L11.08 19.76Z"/>',
  bell: '<path style="fill:currentColor;stroke:none" d="M3.79 18.71Q3.07 18.71 2.66 18.35Q2.25 17.99 2.25 17.46Q2.25 17.17 2.34 16.88Q2.44 16.59 2.71 16.25Q2.97 15.91 3.09 15.74Q3.21 15.57 3.67 15.11Q4.13 14.66 4.18 14.61Q4.95 13.79 5.14 11.23Q5.24 4.9 9.01 3.5Q9.3 2.44 10.09 1.76Q10.89 1.09 12 1.09Q13.11 1.09 13.91 1.76Q14.7 2.44 14.99 3.5Q18.76 4.9 18.9 11.23Q19.1 13.83 19.82 14.61Q21.75 16.54 21.75 17.46Q21.75 17.99 21.34 18.35Q20.93 18.71 20.21 18.71L3.79 18.71ZM8.86 20.16L15.19 20.16Q15.09 21.32 14.17 22.11Q13.26 22.91 12 22.91Q10.74 22.91 9.85 22.11Q8.96 21.32 8.86 20.16Z"/>',
  bookmark: '<path style="fill:currentColor;stroke:none" d="M5.7 21.92Q4.67 21.92 4.67 20.71L4.67 4.97Q4.67 2.08 7.51 2.08L16.44 2.08Q19.33 2.08 19.33 4.97L19.33 20.71Q19.33 21.92 18.3 21.92Q17.87 21.92 17.18 21.32L12.43 16.74Q12.17 16.48 12 16.48Q11.83 16.48 11.53 16.74L7.39 20.75Q6.18 21.92 5.7 21.92Z"/>',
  flag: '<path style="fill:currentColor;stroke:none" d="M3.25 22.53Q2.45 22.53 2.45 21.73L2.45 3.87Q2.45 2.57 3.65 2.02Q4.9 1.47 6.81 1.47Q8.87 1.47 12.03 2.45Q15.18 3.42 17.04 3.42Q18.14 3.42 19.22 3.17Q20.3 2.92 20.4 2.92Q20.85 2.92 21.2 3.2Q21.55 3.47 21.55 3.87L21.55 14.76Q21.55 16.06 20.3 16.66Q19.05 17.22 17.19 17.22Q15.34 17.22 12.15 16.24Q8.97 15.26 6.96 15.26Q5.35 15.26 4.1 15.76L4.1 21.73Q4.1 22.08 3.85 22.31Q3.6 22.53 3.25 22.53Z"/>',
  bolt: '<path style="fill:currentColor;stroke:none" d="M5.31 13.99Q4.57 13.99 4.57 13.3Q4.57 12.96 4.86 12.62L14.41 0.66Q14.95 -0.03 15.57 0.29Q16.18 0.61 15.89 1.39L12.69 9.96L18.69 9.96Q19.43 9.96 19.43 10.65Q19.43 11.04 19.14 11.34L9.59 23.34Q9.05 24.03 8.46 23.69Q7.87 23.34 8.16 22.56L11.26 13.99L5.31 13.99Z"/>',
  chat: '<path style="fill:currentColor;stroke:none" d="M1.49 10.91Q1.49 7.26 4.59 4.67Q7.68 2.09 12 2.09Q16.32 2.09 19.41 4.67Q22.51 7.26 22.51 10.91Q22.51 14.56 19.41 17.14Q16.32 19.73 12 19.73Q11.02 19.73 10.17 19.59Q9.46 19.41 7.99 20.33Q6.52 21.24 4.92 21.64Q3.9 21.91 4.65 21.11Q5.5 20.26 5.81 19.37Q6.12 18.48 5.54 17.86L5.01 17.5Q1.49 14.92 1.49 10.91Z"/>',
  calendar: '<path d="M8 2v4"/><path d="M16 2v4"/><path style="fill:currentColor" d="M5 4h14a2 2 0 0 1 2 2v2H3V6a2 2 0 0 1 2-2z"/><path style="fill:currentColor" d="M3 12h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  cart: '<path style="fill:currentColor;stroke:none" d="M0.63 3.04Q0.63 2.31 1.37 2.31L4.81 2.31Q5.55 2.31 5.82 2.58Q6.1 2.86 6.19 3.46L6.37 4.7L22.45 4.7Q23.37 4.7 23.37 5.52Q23.37 5.57 23.35 5.68Q23.32 5.8 23.32 5.89L22.54 11.08Q22.18 13.38 20.15 13.38L7.66 13.38L7.8 14.43Q7.93 15.4 8.81 15.4L20.11 15.4Q20.38 15.4 20.61 15.61Q20.84 15.81 20.84 16.13Q20.84 16.46 20.61 16.69Q20.38 16.92 20.11 16.92L8.62 16.92Q6.6 16.92 6.28 14.62L4.67 3.82L1.37 3.82Q1.04 3.82 0.84 3.59Q0.63 3.36 0.63 3.04ZM7.8 20.09Q7.8 19.44 8.26 18.96Q8.72 18.48 9.4 18.48Q10.05 18.48 10.53 18.96Q11.01 19.44 11.01 20.09Q11.01 20.77 10.53 21.23Q10.05 21.69 9.4 21.69Q8.72 21.69 8.26 21.23Q7.8 20.77 7.8 20.09ZM17.03 20.09Q17.03 19.44 17.51 18.96Q17.99 18.48 18.64 18.48Q19.28 18.48 19.74 18.96Q20.2 19.44 20.2 20.09Q20.2 20.77 19.74 21.23Q19.28 21.69 18.64 21.69Q17.99 21.69 17.51 21.23Q17.03 20.77 17.03 20.09Z"/>',
  book: '<path style="fill:currentColor;stroke:none" d="M6.98 19.72Q4.43 19.72 2.87 21.03Q2.42 21.38 1.92 21.38Q1.02 21.38 1.02 20.38L1.02 5.23Q1.47 4.33 3.05 3.47Q4.63 2.62 6.48 2.62Q8.04 2.62 9.42 3.3Q10.8 3.97 11.35 4.98L11.35 21.23Q11.3 21.23 11.15 21.13Q11 21.03 10.77 20.93Q10.55 20.83 10.5 20.78Q9.04 19.72 6.98 19.72ZM17.02 19.72Q14.81 19.72 13.5 20.78Q13.45 20.83 13.23 20.93Q13 21.03 12.85 21.13Q12.7 21.23 12.65 21.23L12.65 4.98Q13.2 3.97 14.58 3.3Q15.96 2.62 17.52 2.62Q19.37 2.62 20.95 3.47Q22.53 4.33 22.98 5.23L22.98 20.38Q22.98 21.38 22.08 21.38Q21.58 21.38 21.13 21.03Q19.57 19.72 17.02 19.72Z"/>',
  camera: '<path style="fill:currentColor;stroke:none" d="M4.02 20.8Q1.13 20.8 1.13 17.95L1.13 8.29Q1.13 5.4 4.02 5.4L6.13 5.4Q6.91 5.4 7.47 4.8L8.25 3.98Q8.98 3.2 10.1 3.2L13.81 3.2Q15.06 3.2 15.71 3.98L16.44 4.8Q17 5.4 17.78 5.4L19.94 5.4Q22.87 5.4 22.87 8.29L22.87 17.95Q22.87 20.8 19.94 20.8L4.02 20.8ZM8.42 16.4Q9.89 17.87 12 17.87Q14.11 17.87 15.58 16.4Q17.05 14.93 17.05 12.82Q17.05 10.71 15.58 9.22Q14.11 7.73 12 7.73Q9.89 7.73 8.42 9.22Q6.95 10.71 6.95 12.82Q6.95 14.93 8.42 16.4ZM17.82 10.21Q18.17 10.53 18.64 10.53Q19.12 10.53 19.44 10.21Q19.76 9.89 19.76 9.41Q19.76 8.94 19.44 8.59Q19.12 8.25 18.64 8.25Q18.17 8.25 17.82 8.59Q17.48 8.94 17.48 9.41Q17.48 9.89 17.82 10.21ZM14.57 15.39Q13.51 16.44 12 16.44Q10.49 16.44 9.41 15.39Q8.33 14.33 8.33 12.82Q8.33 11.31 9.41 10.23Q10.49 9.15 12 9.15Q13.51 9.15 14.57 10.23Q15.62 11.31 15.62 12.82Q15.62 14.33 14.57 15.39Z"/>',
  music: '<path style="fill:currentColor;stroke:none" d="M18.78 6.05Q18.78 6.66 18.13 6.81L12.96 7.92Q12.61 7.98 12.51 8.13Q12.4 8.28 12.4 8.68L12.4 18.61Q12.4 20.78 11.11 21.9Q9.82 23.01 8.36 23.01Q6.99 23.01 6.1 22.2Q5.22 21.39 5.22 20.13Q5.22 17.54 8.46 16.89L10.18 16.48Q10.84 16.33 10.84 15.57L10.79 3.52Q10.79 2.56 11.95 2.31L17.67 1.09Q18.13 0.99 18.45 1.24Q18.78 1.5 18.78 1.95L18.78 6.05Z"/>',
  globe: '<path style="fill:currentColor;stroke:none" d="M19.66 19.66Q16.45 22.88 12 22.88Q7.55 22.88 4.34 19.66Q1.12 16.45 1.12 12Q1.12 7.55 4.34 4.34Q7.55 1.12 12 1.12Q16.45 1.12 19.66 4.34Q22.88 7.55 22.88 12Q22.88 16.45 19.66 19.66ZM8.83 6.33Q10.11 6.58 11.34 6.58L11.34 3.16Q9.91 3.67 8.83 6.33ZM12.61 3.16L12.61 6.58Q13.84 6.58 15.12 6.33Q14.15 3.72 12.61 3.16ZM14.91 3.47Q15.78 4.49 16.39 6.02Q17.26 5.72 18.03 5.31Q16.75 4.13 14.91 3.47ZM5.92 5.31Q6.84 5.77 7.61 6.02Q8.27 4.39 9.04 3.47Q7.3 4.08 5.92 5.31ZM17.42 11.39L20.99 11.39Q20.74 8.32 18.95 6.23Q17.88 6.84 16.75 7.2Q17.36 9.24 17.42 11.39ZM3.01 11.39L6.53 11.39Q6.58 9.24 7.2 7.2Q6.18 6.89 5.05 6.23Q3.26 8.32 3.01 11.39ZM12.61 11.39L16.14 11.39Q16.09 9.6 15.53 7.5Q14.3 7.76 12.61 7.86L12.61 11.39ZM7.86 11.39L11.34 11.39L11.34 7.86Q9.7 7.76 8.47 7.5Q7.96 9.24 7.86 11.39ZM3.01 12.61Q3.26 15.63 5.05 17.82Q6.18 17.16 7.2 16.85Q6.58 14.76 6.53 12.61L3.01 12.61ZM7.86 12.61Q7.96 14.81 8.47 16.55Q9.7 16.29 11.34 16.19L11.34 12.61L7.86 12.61ZM12.61 16.19Q14.3 16.29 15.53 16.55Q16.04 14.81 16.14 12.61L12.61 12.61L12.61 16.19ZM16.75 16.85Q17.77 17.16 18.9 17.82Q20.84 15.47 20.99 12.61L17.42 12.61Q17.36 14.76 16.75 16.85ZM8.83 17.72Q9.91 20.38 11.34 20.89L11.34 17.47Q10.11 17.47 8.83 17.72ZM12.61 17.47L12.61 20.89Q14.15 20.33 15.12 17.72Q13.84 17.47 12.61 17.47ZM5.97 18.69Q7.4 19.97 8.99 20.53Q8.32 19.77 7.61 18.03Q6.53 18.39 5.97 18.69ZM16.39 18.03Q15.73 19.66 14.96 20.53Q16.75 19.87 18.03 18.74Q17.26 18.34 16.39 18.03Z"/>',
  shield: '<path style="fill:currentColor;stroke:none" d="M11.97 22.78Q11.67 22.78 11.27 22.58Q6.36 19.8 4.74 18.2Q3.12 16.61 3.12 13.82L3.12 5.67Q3.12 4.3 4.48 3.8Q5.55 3.39 11.11 1.37Q11.57 1.22 11.97 1.22Q12.43 1.22 12.89 1.37Q17.95 3.19 19.47 3.8Q20.88 4.41 20.88 5.67L20.88 13.82Q20.88 16.61 19.26 18.2Q17.64 19.8 12.73 22.58Q12.33 22.78 11.97 22.78Z"/>',
  gift: '<path style="fill:currentColor;stroke:none" d="M11.16 12.22L4.51 12.22Q2.92 12.22 2.92 10.81L2.92 8.61Q2.92 7.2 4.51 7.2L6.71 7.2Q5.79 6.4 5.79 5.17Q5.79 3.85 6.73 2.95Q7.68 2.04 9.05 2.04Q11.25 2.04 12 4.11Q12.75 2.04 14.95 2.04Q16.36 2.04 17.29 2.92Q18.21 3.8 18.21 5.17Q18.21 6.36 17.29 7.2L19.49 7.2Q21.08 7.2 21.08 8.61L21.08 10.81Q21.08 12.22 19.49 12.22L12.84 12.22L12.84 7.2L14.25 7.2Q15.35 7.2 15.99 6.6Q16.63 6.01 16.63 5.21Q16.63 4.47 16.14 4.02Q15.66 3.58 14.86 3.58Q13.98 3.58 13.39 4.25Q12.79 4.91 12.79 6.01L12.79 7.2L11.21 7.2L11.21 6.01Q11.21 4.91 10.61 4.25Q10.02 3.58 9.14 3.58Q8.34 3.58 7.86 4.02Q7.37 4.47 7.37 5.21Q7.37 6.01 8.01 6.6Q8.65 7.2 9.75 7.2L11.16 7.2L11.16 12.22ZM11.16 21.96L6.76 21.96Q4.29 21.96 4.29 19.58L4.29 13.23L11.16 13.23L11.16 21.96ZM12.84 13.23L19.71 13.23L19.71 19.58Q19.71 21.96 17.24 21.96L12.84 21.96L12.84 13.23Z"/>',
  coffee: '<path d="M10 2v2"/><path d="M14 2v2"/><path d="M6 2v2"/><path style="fill:currentColor" d="M4 8h12a1 1 0 0 1 1 1v8a4 4 0 0 1-4 4H7a4 4 0 0 1-4-4V9a1 1 0 0 1 1-1z"/><path d="M17 8h1a4 4 0 1 1 0 8h-1"/>',
  rocket: '<path style="fill:currentColor;stroke:none" d="M20.79 1.19Q20.94 1.14 21.19 1.14Q22.09 1.34 21.94 2.19Q21.34 5.81 20.35 8.3Q19.35 10.68 16.72 14.11Q15.88 15.25 15.73 16.7Q15.48 18.73 14.88 19.48Q12.6 21.96 10.56 22.81Q10.51 22.86 10.36 22.86Q9.96 22.86 9.96 22.36L10.31 18.19L10.31 18.09Q10.31 17.69 9.81 17.69Q8.67 17.79 7.63 16.84Q6.58 15.95 6.58 15.01L6.58 14.91Q6.48 14.51 6.04 14.61L2.66 15.5Q2.46 15.6 2.31 15.5Q1.91 15.35 2.11 14.91Q3.6 11.48 4.45 10.63Q5.14 9.94 7.38 9.24Q8.52 8.94 9.42 8.05Q12.65 4.77 14.43 3.73Q16.47 2.53 20.79 1.19ZM14.14 9.71Q14.73 10.34 15.58 10.34Q16.42 10.34 17.02 9.71Q17.61 9.09 17.61 8.25Q17.61 7.4 17.02 6.81Q16.42 6.21 15.58 6.21Q14.73 6.21 14.14 6.81Q13.54 7.4 13.54 8.25Q13.54 9.09 14.14 9.71ZM6.73 16.75Q6.19 17.04 6.04 18.68Q6.04 19.18 6.48 19.18L6.53 19.18Q8.22 19.03 8.47 18.48Q8.52 18.63 8.52 18.93Q8.52 20.17 6.73 20.77L4.75 20.97L4.7 20.97Q4.25 20.97 4.25 20.47L4.45 18.48Q5.04 16.7 6.29 16.7Q6.58 16.7 6.73 16.75Z"/>',
  cog: '<path style="fill:currentColor;stroke:none" d="M9.64 22.61Q7.9 22.21 6.51 21.42L6.56 20.27Q6.66 19.13 5.86 18.38Q5.07 17.64 3.98 17.69L2.73 17.79Q1.89 16.45 1.44 14.81L2.44 13.96Q3.28 13.22 3.28 12.12Q3.28 11.03 2.44 10.29L1.39 9.39Q1.79 7.8 2.58 6.46L3.98 6.56Q5.07 6.61 5.86 5.86Q6.66 5.12 6.56 3.98L6.46 2.58Q7.8 1.79 9.39 1.39L10.34 2.39Q11.08 3.23 12.15 3.23Q13.22 3.23 13.96 2.39L14.81 1.44Q16.45 1.89 17.79 2.73L17.74 3.98Q17.69 5.12 18.43 5.86Q19.18 6.61 20.32 6.56L21.42 6.46Q22.21 7.85 22.61 9.59L21.86 10.29Q21.07 11.03 21.07 12.12Q21.07 13.22 21.86 13.96L22.56 14.61Q22.11 16.35 21.22 17.74L20.32 17.69Q19.18 17.64 18.43 18.38Q17.69 19.13 17.74 20.27L17.79 21.22Q16.4 22.11 14.61 22.56L13.96 21.86Q13.22 21.02 12.15 21.02Q11.08 21.02 10.34 21.86L9.64 22.61ZM11.98 16.5Q13.86 16.5 15.2 15.16Q16.55 13.81 16.55 11.98Q16.55 10.14 15.2 8.8Q13.86 7.45 11.98 7.45Q10.14 7.45 8.8 8.77Q7.45 10.09 7.45 11.98Q7.45 13.86 8.8 15.18Q10.14 16.5 11.98 16.5Z"/>',
  mail: '<path style="fill:currentColor;stroke:none" d="M13.23 12.51Q12.58 13.16 12.02 13.16Q11.47 13.16 10.82 12.51L2.09 3.93Q2.6 3.41 3.86 3.41L19.87 3.41Q21.35 3.41 21.91 3.97L13.23 12.51ZM1.26 18.96Q1.02 18.5 1.02 17.48L1.02 6.52Q1.02 5.55 1.26 5.09L8.31 12L1.26 18.96ZM22.74 18.96L15.74 12L22.74 5.09Q22.98 5.55 22.98 6.52L22.98 17.48Q22.98 18.5 22.74 18.96ZM4.13 20.59Q2.74 20.59 2.14 20.07L9.33 12.97L9.98 13.67Q10.96 14.6 12.02 14.6Q13.09 14.6 14.07 13.67L14.76 12.97L21.91 20.07Q21.4 20.59 20.14 20.59L4.13 20.59Z"/>',
  pin: '<path style="fill:currentColor;stroke:none" d="M6.27 15.32Q5.77 15.32 5.45 15.02Q5.13 14.73 5.13 14.23Q5.13 13.73 5.54 13.23L8.5 10Q8.86 9.54 8.82 9.23L8.32 5.68Q8.23 5.36 8.04 5.23L5.68 3.5Q4.91 2.91 4.91 2.18Q4.91 1.68 5.27 1.31Q5.63 0.95 6.18 0.95L17.82 0.95Q18.37 0.95 18.73 1.31Q19.09 1.68 19.09 2.18Q19.09 2.91 18.32 3.5L15.91 5.23Q15.77 5.32 15.68 5.68L15.18 9.23Q15.14 9.59 15.46 10L18.46 13.23Q18.87 13.68 18.87 14.23Q18.87 14.73 18.55 15.02Q18.23 15.32 17.73 15.32L12.86 15.32L12.86 20.32Q12.86 21 12.68 21.66Q12.5 22.32 12.32 22.69Q12.14 23.05 12 23.05Q11.86 23.05 11.68 22.69Q11.5 22.32 11.32 21.66Q11.14 21 11.14 20.32L11.14 15.32L6.27 15.32Z"/>',
  tag: '<path style="fill:currentColor;stroke:none" d="M10.86 21.3L1.36 11.8Q0.59 11.02 0.59 9.61L0.59 5.93Q0.59 5.2 0.79 4.82Q1 4.43 1.59 3.84L3.82 1.56Q4.41 0.97 4.79 0.79Q5.18 0.61 5.91 0.61L9.59 0.61Q11 0.61 11.77 1.38L21.32 10.89Q23.41 13.02 21.28 15.16L15.14 21.3Q12.95 23.39 10.86 21.3ZM6.57 8Q6.95 8.39 7.54 8.39Q8.14 8.39 8.5 8Q8.86 7.61 8.86 7.07Q8.86 6.52 8.48 6.11Q8.09 5.7 7.54 5.7Q6.95 5.7 6.57 6.11Q6.18 6.52 6.18 7.07Q6.18 7.61 6.57 8Z"/>',
  cloud: '<path style="fill:currentColor;stroke:none" d="M5.48 19.27Q3.47 19.27 2.22 18.16Q0.97 17.05 0.97 15.23Q0.97 13.77 1.81 12.66Q2.66 11.55 4.07 11.18Q4.25 8.45 6.27 6.59Q8.29 4.72 10.98 4.72Q12.98 4.72 14.64 5.77Q16.3 6.82 17.21 8.68Q19.71 8.64 21.37 10.16Q23.03 11.68 23.03 13.96Q23.03 16.18 21.43 17.73Q19.84 19.27 17.52 19.27L5.48 19.27Z"/>',
  wrench: '<path style="fill:currentColor;stroke:none" d="M2.76 21.43Q1.7 20.32 1.74 18.97Q1.78 17.63 2.98 16.44Q3.83 15.58 6.63 13.66Q9.42 11.74 10.66 10.51Q11.42 9.74 11.49 8.42Q11.55 7.09 11.79 5.6Q12.02 4.11 13.26 2.91Q14.75 1.51 16.93 1.57Q19.1 1.63 20.6 3.13Q21.28 3.9 21.36 4.24L18.08 5.09Q16.93 5.39 17.23 6.54L18.68 11.96Q18.16 12.17 16.44 12.32Q14.71 12.47 13.86 13.32Q12.62 14.6 10.44 17.67Q8.27 20.74 7.76 21.26Q6.56 22.41 5.22 22.45Q3.87 22.49 2.76 21.43ZM13.64 8.2L15.65 7.69Q15.99 7.61 15.9 7.22Q15.82 6.92 15.48 7.01L13.47 7.56Q13.13 7.65 13.22 7.95Q13.34 8.25 13.64 8.2ZM19.66 11.53L18.68 7.95Q19.1 7.99 19.49 7.91L22.13 7.18Q22.3 7.99 21.9 8.99Q21.49 10 20.68 10.72Q20.21 11.19 19.66 11.53ZM13.9 9.23L15.9 8.72Q16.24 8.63 16.16 8.29Q16.07 7.95 15.73 8.03L13.73 8.59Q13.39 8.67 13.47 8.97Q13.6 9.27 13.9 9.23ZM14.15 10.29L16.2 9.74Q16.5 9.65 16.41 9.31Q16.33 9.01 15.99 9.1L13.98 9.65Q13.64 9.74 13.73 10.04Q13.81 10.38 14.15 10.29ZM3.7 19Q3.7 19.64 4.13 20.06Q4.56 20.49 5.22 20.49Q5.88 20.49 6.31 20.06Q6.77 19.59 6.77 18.97Q6.77 18.36 6.31 17.89Q5.84 17.42 5.2 17.42Q4.56 17.42 4.13 17.89Q3.7 18.36 3.7 19Z"/>',
  pen: '<path style="fill:currentColor;stroke:none" d="M20.67 5.74L18.26 3.33L19.66 2Q20.8 0.99 21.68 1.87L22.12 2.32Q23.14 3.33 22.06 4.41L20.67 5.74ZM4.66 21.68L1.56 22.88Q1.31 23.01 1.08 22.79Q0.86 22.57 0.99 22.31L2.32 19.28L17.13 4.47L19.47 6.87L4.66 21.68Z"/>',
  trophy: '<path d="M6 9H4.5a2.5 2.5 0 0 1 0-5H6"/><path d="M18 9h1.5a2.5 2.5 0 0 0 0-5H18"/><path d="M4 22h16"/><path d="M10 14.66V17c0 .55-.47.98-.97 1.21C7.85 18.75 7 20.24 7 22"/><path d="M14 14.66V17c0 .55.47.98.97 1.21C16.15 18.75 17 20.24 17 22"/><path style="fill:currentColor" d="M18 2H6v7a6 6 0 0 0 12 0V2Z"/>',
};
const FOLDER_ICON_KEYS = Object.keys(FOLDER_ICONS);
const folderSvg = (name, size, viewBox) => `<svg class="fi" viewBox="${viewBox || '0 0 24 24'}" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" width="${size || 20}" height="${size || 20}">${FOLDER_ICONS[name] || FOLDER_ICONS.folder}</svg>`;
const fsvg = (p, size) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" width="${size || 16}" height="${size || 16}">${p}</svg>`;
const FI_X = '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>', FI_EDIT = '<path d="M21.174 6.812a1 1 0 0 0-3.986-3.987L3.842 16.174a2 2 0 0 0-.5.83l-1.321 4.352a.5.5 0 0 0 .623.622l4.353-1.32a2 2 0 0 0 .83-.497z"/><path d="m15 5 4 4"/>', FI_TRASH = '<path d="M3 6h18"/><path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/><path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/><line x1="10" x2="10" y1="11" y2="17"/><line x1="14" x2="14" y1="11" y2="17"/>';
const FI_UP = '<path d="m18 15-6-6-6 6"/>', FI_DOWN = '<path d="m6 9 6 6 6-6"/>', FI_PLUS = '<path d="M5 12h14"/><path d="M12 5v14"/>', FI_CHECK = '<path d="M20 6 9 17l-5-5"/>';

S.folders = [];
S.folderFilter = 'all';
const FOLDER_MAX = 20;
const folderPlural = n => n % 10 === 1 && n % 100 !== 11 ? 'чат' : (n % 10 >= 2 && n % 10 <= 4 && (n % 100 < 12 || n % 100 > 14)) ? 'чата' : 'чатов';

function folderStoreKey() { return 'chat_folder_filter_' + (S.user?.id || 0) + '_' + (S.server || ''); }

async function loadFolders() {
  const r = await api('GET', '/folders');
  if (!Array.isArray(r)) return;
  S.folders = r;
  try { const v = localStorage.getItem(folderStoreKey()); if (v && v !== 'all' && S.folders.some(f => String(f.id) === v)) S.folderFilter = +v; } catch {}
  foldersChanged();
}
// Сообщение сервера «папки изменились» приходит и после наших собственных правок: перезагружаем только когда всё стихло,
// иначе запоздавший ответ затирал бы только что сделанное (быстрые нажатия «выше» подряд)
let _fReloadT = null, _fBusy = 0;
function scheduleFoldersReload() {
  clearTimeout(_fReloadT);
  _fReloadT = setTimeout(() => { if (_fBusy > 0) scheduleFoldersReload(); else loadFolders(); }, 350);
}
async function folderApi(method, path, body) {
  _fBusy++;
  try { return await api(method, path, body); } finally { _fBusy--; }
}
// Папки изменились (загрузка, правка здесь или на другом устройстве): всё, что их показывает, обновляется
function foldersChanged() {
  if (S.folderFilter !== 'all' && !S.folders.some(f => f.id === S.folderFilter)) S.folderFilter = 'all';
  if (!S.folders.length) S.folderFilter = 'all';
  if (typeof renderAccountRail === 'function') renderAccountRail();
  if (typeof renderRail === 'function') renderRail();
  renderChatList();
  if (typeof _sidebarTab !== 'undefined' && _sidebarTab === 'settings' && typeof CS !== 'undefined' && CS.sec === 'folders') csRefresh();
}

const folderById = id => S.folders.find(f => f.id === id);
const chatInFolder = (c, f) => !!f && f.chat_ids.includes(c.id);
// Чат виден при выбранном фильтре
function folderPass(c) { return S.folderFilter === 'all' || chatInFolder(c, folderById(S.folderFilter)); }
// Папка для значка на аватарке: первая по порядку из тех, в которых лежит чат
function folderOfChat(c) { return S.folders.find(f => f.chat_ids.includes(c.id)) || null; }
// Значок на аватарке занимает весь круг, а рисунок (11 px) отступает внутри самого viewBox:
// размер рамки совпадает с кругом, и при любом масштабе интерфейса нечему округляться по-разному
const FOLDER_BADGE_VIEWBOX = '-9.8 -9.8 43.6 43.6';
function folderBadgeHtml(c) {
  if (S.folderFilter !== 'all') return '';   // внутри папки значок лишний: и так понятно
  const f = folderOfChat(c);
  return f ? `<span class="fbd" style="--fc:${f.color}" title="Папка «${esc(f.name)}»">${folderSvg(f.icon, 20, FOLDER_BADGE_VIEWBOX)}</span>` : '';
}
function folderUnread(f) {
  let n = 0;
  for (const c of S.chats) {
    if (!f.chat_ids.includes(c.id) || (S.mutedChats && S.mutedChats.has(c.id))) continue;
    n += c.has_topics ? (S.topics[c.id] || []).reduce((s, t) => s + (S.unread[t.id] || 0), 0) : (S.unread[c.id] || 0);
  }
  return n;
}
function folderSelect(id) {
  S.folderFilter = id;
  try { localStorage.setItem(folderStoreKey(), String(id)); } catch {}
  if (typeof renderAccountRail === 'function') renderAccountRail();
  if (typeof renderRail === 'function') renderRail();
  renderChatList();
}

// ── Панель папок (разметка; в клиенте Electron она часть бара учётных записей) ──
function foldersRailHtml(withSep) {
  if (!S.folders.length) return '';
  const unreadAll = S.folders.reduce((s, f) => s + folderUnread(f), 0);
  const btn = (id, ic, name, sub, cnt, color) => {
    const on = S.folderFilter === id;
    const badge = cnt > 0 ? `<span class="acc-badge">${cnt > 99 ? '99+' : cnt}</span>` : '';
    return `<button type="button" class="acc-btn fld-btn${on ? ' active' : ''}" data-fid="${typeof id === 'number' ? id : 'all'}" style="--fc:${color || 'var(--accent)'}" data-on-click="folderSelect" data-a-click="${esc(JSON.stringify([typeof id === 'number' ? id : 'all']))}"${typeof id === 'number' ? ` data-on-contextmenu="folderItemMenu" data-a-contextmenu="${esc(JSON.stringify(["__event", id]))}"` : ''} aria-label="${esc(name)}" aria-pressed="${on}">
      <span class="fld-ic">${ic}</span>${badge}<span class="acc-tip"><b>${esc(name)}</b><span>${esc(sub)}</span></span></button>`;
  };
  return (withSep ? '<span class="rail-sep"></span>' : '') + `<div class="rail-folders" id="rail-folders">` +
    btn('all', folderSvg('chat', 22), 'Все чаты', S.chats.length + ' ' + folderPlural(S.chats.length), unreadAll, '') +
    S.folders.map(f => btn(f.id, folderSvg(f.icon, 22), f.name, f.chat_ids.length + ' ' + folderPlural(f.chat_ids.length), folderUnread(f), f.color)).join('') + '</div>';
}
// Счётчики на кнопках папок: меняются часто, поэтому правим только их, не пересобирая бар
function updateFolderBadges() {
  const box = document.getElementById('rail-folders');
  if (!box) return;
  box.querySelectorAll('.fld-btn').forEach(b => {
    const id = b.dataset.fid;
    const n = id === 'all' ? S.folders.reduce((s, f) => s + folderUnread(f), 0) : folderUnread(folderById(+id) || { chat_ids: [] });
    let el = b.querySelector('.acc-badge');
    if (n > 0) { if (!el) { el = document.createElement('span'); el.className = 'acc-badge'; b.querySelector('.fld-ic').after(el); } el.textContent = n > 99 ? '99+' : n; }
    else if (el) el.remove();
  });
}
// Много папок не помещается в бар: тогда он прокручивается, а подсказки показывает системная
// Подсказки бара (название, сервер или адрес записи): одна на всё приложение, поверх остальных слоёв.
// Внутри самой кнопки их закрывал список чатов: бар лежит ниже него по порядку наложения
let _railTip = null;
function railTipsInit() {
  if (_railTip) return;
  const rail = document.getElementById('acc-rail');
  if (!rail) return;
  const tip = _railTip = document.createElement('div');
  tip.className = 'acc-tip rail-tip';
  document.body.appendChild(tip);
  const hide = () => tip.classList.remove('visible');
  rail.addEventListener('mouseover', e => {
    const b = e.target.closest?.('.acc-btn');
    const src = b && rail.contains(b) && b.querySelector('.acc-tip');
    if (!src) { hide(); return; }
    tip.innerHTML = src.innerHTML;
    // rect и style.left считаются в разных пикселях при масштабе окна: берём пробу (см. zoomMetrics)
    const m = typeof zoomMetrics === 'function' ? zoomMetrics() : { k: 1, vh: window.innerHeight };
    tip.style.left = '0px'; tip.style.top = '0px';
    const r = b.getBoundingClientRect(), th = tip.getBoundingClientRect().height;
    tip.style.left = Math.round((r.right + 14) / m.k) + 'px';
    tip.style.top = Math.round(Math.max(6, Math.min(m.vh - th - 6, r.top + r.height / 2 - th / 2)) / m.k) + 'px';
    tip.classList.add('visible');
  });
  rail.addEventListener('mouseleave', hide);
  rail.addEventListener('click', hide);
  rail.addEventListener('scroll', hide, true);
}
function foldersRailFit() {
  railTipsInit();
  const box = document.getElementById('rail-folders');
  if (!box) return;
  box.classList.remove('scroll');
  box.querySelectorAll('.fld-btn').forEach(b => b.removeAttribute('title'));   // свою подсказку рисует railTipsInit, встроенная была бы второй
  const rail = box.parentElement;
  if (rail.scrollHeight > rail.clientHeight + 1) box.classList.add('scroll');
}

// ── Небольшое меню у курсора (папка в баре, «В папку» у чата) ──
// items: { label, icon (путь svg) | html, danger, check, keep, fn } или { sep: true }
function folderMenu(e, items, at) {
  e.preventDefault(); e.stopPropagation();
  let m = document.getElementById('fld-menu');
  if (!m) { m = document.createElement('div'); m.className = 'ctx-menu fld-menu'; m.id = 'fld-menu'; document.body.appendChild(m); }
  const paint = () => {
    m.innerHTML = items.map((it, i) => it.sep ? '<div class="ctx-sep"></div>'
      : `<button type="button" data-i="${i}" class="${it.danger ? 'ctx-danger' : ''}">${it.html || fsvg(it.icon, 16)}<span>${esc(it.label)}</span>${it.check ? `<i class="fld-ck">${fsvg(FI_CHECK, 15)}</i>` : ''}</button>`).join('');
  };
  paint();
  m.onclick = ev => {
    const b = ev.target.closest('button[data-i]'); if (!b) return;
    ev.stopPropagation();
    const it = items[+b.dataset.i];
    if (!it.keep) { m.style.display = 'none'; const cm = document.getElementById('ctx-chat-menu'); if (cm) cm.style.display = 'none'; }
    it.fn(it, paint);
  };
  m.style.display = 'block';
  placeCtxMenu(m, at ? at.x : e.clientX, at ? at.y : e.clientY, !at && e.currentTarget && e.type === 'click' ? e.currentTarget.getBoundingClientRect() : null);
  m.classList.add('open');
}
function folderMenuClose() { const m = document.getElementById('fld-menu'); if (m) { m.style.display = 'none'; m.classList.remove('open'); } }
document.addEventListener('click', e => { if (!e.target.closest('#fld-menu')) folderMenuClose(); });
document.addEventListener('keydown', e => { if (e.key === 'Escape') folderMenuClose(); });

function folderItemMenu(e, id) {
  const f = folderById(id); if (!f) return;
  folderMenu(e, [
    { label: 'Переименовать', icon: FI_EDIT, fn: () => openFolderEditor(f, true) },
    { label: 'Значок и цвет', html: `<span class="fld-mini" style="--fc:${f.color}">${folderSvg(f.icon, 13)}</span>`, fn: () => openFolderEditor(f) },
    { sep: true },
    { label: 'Удалить папку', icon: FI_TRASH, danger: true, fn: () => deleteFolder(f.id) },
  ]);
}

// «В папку» в меню чата — подменю в самом меню, как «Прочитано» у сообщения: по наведению (или нажатию) рядом раскрывается карточка
// со списком папок. Нажатие на папку ставит или снимает галочку, меню остаётся открытым
function ctxSubFill() {
  const fly = document.getElementById('ctx-sub-fly'); if (!fly) return;
  const id = S.ctxChatId;
  fly.innerHTML = S.folders.map(f => `<button type="button" data-sf="${f.id}"><span class="fld-mini" style="--fc:${f.color}">${folderSvg(f.icon, 13)}</span><span>${esc(f.name)}</span>${f.chat_ids.includes(id) ? `<i class="fld-ck">${fsvg(FI_CHECK, 15)}</i>` : ''}</button>`).join('')
    + (S.folders.length ? '<div class="ctx-sep"></div>' : '')
    + `<button type="button" data-sf="new">${fsvg(FI_PLUS, 16)}<span>Новая папка…</span></button>`;
}
// Карточка: вправо от меню, а если до края окна не хватает места — влево; по высоте выровнена по пункту (как ctxReadPlace)
function ctxSubPlace() {
  const menu = document.getElementById('ctx-chat-menu'), wrap = document.getElementById('ctx-chat-folder'), fly = document.getElementById('ctx-sub-fly');
  if (!menu || !wrap || !fly) return;
  const m = zoomMetrics();
  const sc = parseFloat(getComputedStyle(menu).scale) || 1;
  const cr = menu.getBoundingClientRect(), rr = wrap.getBoundingClientRect();
  const fw = fly.offsetWidth * m.k * sc, fh = fly.offsetHeight * m.k * sc, margin = 6;
  const toRight = m.vw - cr.right >= fw + margin + 4 || cr.left < fw + margin + 4;
  fly.classList.toggle('l', !toRight);
  fly.style.left = toRight ? 'calc(100% - 2px)' : 'auto';
  fly.style.right = toRight ? 'auto' : 'calc(100% - 2px)';
  let top = rr.top - cr.top - 7 * m.k * sc;
  const over = cr.top + top + fh - (m.vh - margin);
  if (over > 0) top -= over;
  if (cr.top + top < margin) top = margin - cr.top;
  fly.style.top = (top / (m.k * sc)) + 'px';
}
function ctxSubSet(on) {
  const wrap = document.getElementById('ctx-chat-folder');
  if (!wrap || wrap.classList.contains('open') === on) return;
  if (on) { ctxSubFill(); ctxSubPlace(); }
  wrap.classList.toggle('open', on);
  wrap.querySelector('button')?.setAttribute('aria-expanded', on);
}
function ctxSubHover(on) {
  clearTimeout(S.ctxSubT);
  if (on) ctxWhenStill('ctx-chat-folder', () => ctxSubSet(true)); else S.ctxSubT = setTimeout(() => ctxSubSet(false), 170);
}
function ctxSubToggle(e) {
  e && e.stopPropagation();
  ctxSubSet(!document.getElementById('ctx-chat-folder').classList.contains('open'));
}
// Нажатие внутри карточки: меню чата не закрывается
async function ctxSubClick(e) {
  e.stopPropagation();
  const b = e.target.closest('button[data-sf]'); if (!b) return;
  const id = S.ctxChatId;
  if (b.dataset.sf === 'new') {
    const cm = document.getElementById('ctx-chat-menu'); if (cm) cm.style.display = 'none';
    openFolderEditor(null, false, fid => { if (fid) folderApi('PUT', '/folders/chat/' + id, { folder_ids: [...S.folders.filter(x => x.chat_ids.includes(id)).map(x => x.id), fid] }); });
    return;
  }
  const f = folderById(+b.dataset.sf); if (!f) return;
  f.chat_ids = f.chat_ids.includes(id) ? f.chat_ids.filter(i => i !== id) : [...f.chat_ids, id];
  ctxSubFill(); foldersChanged();
  await folderApi('PUT', '/folders/chat/' + id, { folder_ids: S.folders.filter(x => x.chat_ids.includes(id)).map(x => x.id) });
}

// ── Создание и правка папки ──
let _fe = null;   // { f, st, nameOnly, done }
function openFolderEditor(folder, nameOnly, done) {
  if (!folder && S.folders.length >= FOLDER_MAX) { showActionToast(`Не больше ${FOLDER_MAX} папок`); return; }
  _fe = { f: folder, st: folder ? { name: folder.name, color: folder.color, icon: folder.icon } : { name: '', color: FOLDER_COLORS[0], icon: 'folder' }, nameOnly: !!nameOnly, done };
  paintFolderEditor();
  openModal('modal-folder');
  setTimeout(() => { const i = document.getElementById('fe-name'); if (i) { i.focus(); i.select(); } }, 80);
}
function paintFolderEditor() {
  const { f, st, nameOnly } = _fe;
  const name = document.getElementById('fe-name')?.value ?? st.name;
  st.name = name;
  document.getElementById('fe-title').textContent = f ? (nameOnly ? 'Переименовать папку' : 'Изменить папку') : 'Новая папка';
  document.getElementById('fe-body').innerHTML = `
    <div class="fe-top"><span class="fe-big" style="--fc:${st.color}">${folderSvg(st.icon, 26)}</span>
      <div class="ac-fld"><input id="fe-name" maxlength="30" placeholder="Название папки" autocomplete="off" value="${esc(name)}" data-on-input="feName" data-a-input='["__value"]' data-on-keydown="__h44"></div></div>
    ${nameOnly ? '' : `<div class="fe-l">Цвет</div>
    <div class="fe-cols">${FOLDER_COLORS.map(c => `<button type="button" style="--fc:${c}" class="${c === st.color ? 'on' : ''}" data-on-click="feColor" data-a-click="${esc(JSON.stringify([`${c}`]))}" aria-label="Цвет"></button>`).join('')}</div>
    <div class="fe-l">Значок</div>
    <div class="fe-icons">${FOLDER_ICON_KEYS.map(n => `<button type="button" class="${n === st.icon ? 'on' : ''}" data-on-click="feIcon" data-a-click="${esc(JSON.stringify([`${n}`]))}" style="--fc:${st.color}">${folderSvg(n, 20)}</button>`).join('')}</div>`}
    <div class="ac-foot"><button class="modal-btn-ghost" data-on-click="closeModal" data-a-click='["modal-folder"]'>Отмена</button><button class="modal-btn-primary" id="fe-go" data-on-click="feSave" ${st.name.trim() ? '' : 'disabled'}>${f ? 'Сохранить' : 'Создать'}</button></div>`;
}
function feName(v) { _fe.st.name = v; document.getElementById('fe-go').disabled = !v.trim(); }
function feColor(c) { _fe.st.color = c; const v = document.getElementById('fe-name').value; paintFolderEditor(); const i = document.getElementById('fe-name'); i.value = v; _fe.st.name = v; }
function feIcon(n) { _fe.st.icon = n; feColor(_fe.st.color); }
async function feSave() {
  const { f, st, done } = _fe;
  const name = document.getElementById('fe-name').value.trim();
  if (!name) return;
  closeModal('modal-folder');
  if (f) {
    Object.assign(f, { name, color: st.color, icon: st.icon });
    foldersChanged();
    await folderApi('PATCH', '/folders/' + f.id, { name, color: st.color, icon: st.icon });
  } else {
    const r = await folderApi('POST', '/folders', { name, color: st.color, icon: st.icon });
    if (r?.id) { if (done) await done(r.id); await loadFolders(); }
    else showActionToast(r?.error || 'Не удалось создать папку');
  }
}
async function deleteFolder(id) {
  const f = folderById(id); if (!f) return;
  if (!await showConfirm(`Удалить папку «${f.name}»? Чаты из неё не удаляются, они останутся в списке.`)) return;
  S.folders = S.folders.filter(x => x.id !== id);
  foldersChanged();
  await folderApi('DELETE', '/folders/' + id);
}
async function moveFolder(id, dir) {
  const i = S.folders.findIndex(f => f.id === id), j = i + dir;
  if (i < 0 || j < 0 || j >= S.folders.length) return;
  const [f] = S.folders.splice(i, 1); S.folders.splice(j, 0, f);
  foldersChanged();
  await folderApi('PUT', '/folders/order', { ids: S.folders.map(x => x.id) });
}

// ── Раздел «Папки и пространства» в настройках ──
function csPaneFolders() {
  const n = S.folders.length;
  const rows = S.folders.map((f, i) => `<div class="fp-row" draggable="true" data-fid="${f.id}">
      <span class="fp-grip" title="Перетащите, чтобы изменить порядок">${fsvg('<circle cx="9" cy="12" r="1"/><circle cx="9" cy="5" r="1"/><circle cx="9" cy="19" r="1"/><circle cx="15" cy="12" r="1"/><circle cx="15" cy="5" r="1"/><circle cx="15" cy="19" r="1"/>', 16)}</span>
      <span class="fp-ic" style="--fc:${f.color}">${folderSvg(f.icon, 20)}</span>
      <span class="fp-tx"><b>${esc(f.name)}</b><small>${f.chat_ids.length} ${folderPlural(f.chat_ids.length)}</small></span>
      <span class="fp-acts">
        <button type="button" title="Выше" aria-label="Выше" data-on-click="moveFolder" data-a-click="${esc(JSON.stringify([f.id, -1]))}" ${i === 0 ? 'disabled' : ''}>${fsvg(FI_UP, 16)}</button>
        <button type="button" title="Ниже" aria-label="Ниже" data-on-click="moveFolder" data-a-click="${esc(JSON.stringify([f.id, 1]))}" ${i === n - 1 ? 'disabled' : ''}>${fsvg(FI_DOWN, 16)}</button>
        <button type="button" title="Изменить" aria-label="Изменить" data-on-click="openFolderEditor" data-a-click="${esc(JSON.stringify([folderById(f.id)]))}">${fsvg(FI_EDIT, 16)}</button>
        <button type="button" class="danger" title="Удалить" aria-label="Удалить" data-on-click="deleteFolder" data-a-click="${esc(JSON.stringify([f.id]))}">${fsvg(FI_TRASH, 16)}</button>
      </span></div>`).join('');
  return (typeof csSpacesRows === 'function' ? csSpacesRows() : '') + `<div class="cs-gt">Папки</div><div class="fp-lead">Папки помогают разбирать чаты по темам. Чат добавляется в папку из его меню: правый клик по чату → «В папку».</div>
    <div class="fp-list" id="fp-list">${rows || '<div class="fp-empty">Папок пока нет</div>'}</div>
    <button type="button" class="fp-new" data-on-click="openFolderEditor" data-a-click='[null]' ${n >= FOLDER_MAX ? 'disabled' : ''}>${fsvg(FI_PLUS, 16)}<span>Новая папка</span></button>`;
}
// Перетаскивание строк в настройках
let _fpDrag = null;
document.addEventListener('dragstart', e => { const r = e.target.closest && e.target.closest('.fp-row'); if (!r) return; _fpDrag = +r.dataset.fid; r.classList.add('drag'); e.dataTransfer.effectAllowed = 'move'; try { e.dataTransfer.setData('text/plain', String(_fpDrag)); } catch {} });
document.addEventListener('dragover', e => {
  const r = e.target.closest && e.target.closest('.fp-row'); if (!r || _fpDrag == null) return;
  e.preventDefault();
  document.querySelectorAll('.fp-row.over').forEach(x => x.classList.remove('over'));
  if (+r.dataset.fid !== _fpDrag) r.classList.add('over');
});
document.addEventListener('drop', async e => {
  const r = e.target.closest && e.target.closest('.fp-row'); if (!r || _fpDrag == null) return;
  e.preventDefault();
  const from = S.folders.findIndex(f => f.id === _fpDrag), to = S.folders.findIndex(f => f.id === +r.dataset.fid);
  _fpDrag = null;
  if (from < 0 || to < 0 || from === to) { foldersChanged(); return; }
  const [f] = S.folders.splice(from, 1); S.folders.splice(to, 0, f);
  foldersChanged();
  await folderApi('PUT', '/folders/order', { ids: S.folders.map(x => x.id) });
});
document.addEventListener('dragend', () => { _fpDrag = null; document.querySelectorAll('.fp-row.drag,.fp-row.over').forEach(x => x.classList.remove('drag', 'over')); });

// Функции из const-объявлений: обработчики из HTML (act.js) находят их по имени в window
window.chatInFolder = chatInFolder;
window.folderById = folderById;
window.folderPlural = folderPlural;
window.folderSvg = folderSvg;
window.fsvg = fsvg;
