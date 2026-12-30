Для работы в интернете поставьте перед сервером nginx или другой прокси с сертификатом. Без HTTPS приложения работают, но не будет уведомлений в браузере и установки мобильной версии на экран телефона.

## Что нужно от прокси

- Передавать WebSocket. Через него работают приложения и соединения между серверами (`/fed`), отдельная настройка для федерации не нужна.
- Разрешать крупные файлы.

## Пример для nginx

```nginx
server {
    listen 443 ssl http2;
    server_name chat.example.com;
    # ssl_certificate / ssl_certificate_key ...

    client_max_body_size 500m;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 900s;
        proxy_send_timeout 900s;
    }
}
```

## Прокси на другой машине

По умолчанию сервер верит адресу клиента только от прокси на этой же машине. Если nginx, Docker или CDN стоят отдельно, добавьте их в админке: «Настройки → Сеть и прокси». Незнакомый прокси сервер подскажет сам.

> Без этого все люди будут видны под адресом прокси, и ограничение попыток входа станет общим для всех.
