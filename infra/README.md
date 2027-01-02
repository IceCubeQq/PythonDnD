# PythonDnD — инфраструктура учебного проекта

## Что уже подтверждено в существующем стенде (28.12.2026)

- ВМ Ubuntu, контейнер Django `dndinfo-app` запущен, Docker restart policy `unless-stopped`.
- ALB: **http://84.201.172.239/** — HTTP 200.
- Serverless: **https://bba5226c6vmhj1er50gn.containers.yandexcloud.net/** — ответ `{"service":"dnd-serverless","status":"ok",...}` после восстановления Django.
- Terraform 1.5.7 + provider Yandex Cloud 0.272.0: для фактических 17 ресурсов выполнены `terraform validate` (Success) и read-only import plan: `17 to import, 0 to add, 0 to change, 0 to destroy`. Применения не было.
- ALB уже публикует RPS, 5xx и latency. [Сервисный дашборд](https://console.yandex.cloud/folders/b1g9qjlufpous1fht1cr/application-load-balancer/load-balancer/ds7pk4rsq09sdish3du3/monitoring). Отдельный Monium-алерт и подтверждение письма пока **не проверены**.
- У существующего приложения нет volume, а файлы образов и фактическая облачная конфигурация не содержатся в публичном исходном репозитории. Не удаляйте контейнер и не заменяйте его без резервной копии SQLite.

Воспроизвести проверки существующей инфраструктуры с уже аутентифицированным `yc` **без изменений**:

```bash
bash infra/existing/verify-import.sh
```

Скрипт создаёт временный закрытый каталог; сгенерированные HCL, логи и plan нельзя коммитить, поскольку они могут включать метаданные с секретами. Это проверка импорта, не план деплоя в новой среде.

## Проверки переносимого шаблона

В Cloud Shell с Terraform 1.5.7/provider 0.272.0 проверены `terraform init`, `terraform validate` и полный `terraform plan` с `deploy_workload=true`: **18 to add, 0 to change, 0 to destroy**. Проверялся отдельный пустой state с временными параметрами, не выполнялся apply. SHA-256 проверенного `main.tf`: `f143ad8b60c071a9cf9cf57bf7fced8c890363de62c4fc64fd9cfaebc8edbb29`. Локально: 5 Django-тестов и 2 теста dice worker успешно, migrate, collectstatic, / и /dice/ — 200. Полноценного Docker build/push/сквозного запуска новой версии не было: это отдельное развёртывание с расходами. Живой прежний стенд не заменялся.

## Повторное развёртывание с нуля (отдельный пустой каталог)

Этот корневой Terraform-проект описывает аналоги уже работающих компонентов: VPC, subnet, security groups, Registry, Object Storage, сервисные аккаунты, VM с Docker, ALB/target/backend/router/virtual host и Serverless Container. Он **не предназначен для применения поверх существующего стенда**. Для новой среды используется сборка из публичных исходников, а не копирование старого образа с возможным встроенным секретом.

Дополнительный сценарий для пункта 7: кнопка «Игровые кубики» на главной странице вызывает приватный Serverless Container через IAM-токен ВМ, который генерирует результат броска; ответ показывается в Django. Это исходники новой версии, не заявляется, что этот сценарий уже развёрнут на текущей командной ВМ.

### 1. Требования

Terraform >= 1.5.7, YC CLI, Docker, организация/облако/пустой каталог с разрешениями на создание используемых ресурсов, роль для публикации образов и объектов. Согласуйте расходы с владельцем. Подготовьте собственный публичный SSH-ключ и доверенный IP /32. Не используйте учебный каталог команды для повторного создания.

```bash
yc config list
yc compute image get-latest-from-family ubuntu-2404-lts --folder-id standard-images --format json
cd infra
cp terraform.tfvars.example terraform.tfvars
# заполнить переменные; только публичный SSH-ключ, не приватный
export YC_TOKEN="$(yc iam create-token)"
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -out=bootstrap.tfplan
```

Проверьте, что в плане только предполагаемые новые ресурсы в новом каталоге. Первый этап `deploy_workload=false` создаёт сеть, реестр, бакет и IAM; он НЕ создаёт ВМ, ALB или Serverless. Когда согласованы расходы, применить проверенный план вручную:

```bash
terraform apply bootstrap.tfplan
bash scripts/publish.sh demo-v1
```

Скрипт собирает два образа из исходников, публикует их в новый Registry и выполняет collectstatic во временном контейнере с фиктивным ключом сборки; в бакет попадает **только публичная статика**. Имя тега должно совпадать с `artifact_tag`. Не публикуйте токены, SQLite и .env.

### 2. Второй этап

В `terraform.tfvars` переключить `deploy_workload=true`. Обновить IAM-токен, проверить полный план и только затем применить вручную:

```bash
export YC_TOKEN="$(yc iam create-token)"
terraform plan -out=workload.tfplan
# Проверить каталог, расходы и отсутствие неожиданных удалений
terraform apply workload.tfplan
terraform output
```

Дождаться cloud-init и первого health-check. `curl -fsS "$(terraform output -raw alb_url)/"` должен вернуть HTML. Для проверки кубика открыть `/dice/` в браузере и нажать «Бросить». Проверить CSS через браузер или `curl -I https://storage.yandexcloud.net/<bucket>/static/css/styles.css`. Если таблицы пусты, данные D&D можно загрузить имеющейся командой внутри контейнера `docker exec dndinfo-app python manage.py fetch_dnd_data`; это отдельная операция и требует доступа к API.

### 3. Безопасность и диагностика

- Одноразовый токен YC берётся из CLI; IAM-токены не пишутся в HCL. У ВМ и сервиса отдельные аккаунты, права на чтение образов ограничены реестром. Сервис dice приватный, вызов разрешён только аккаунту приложения.
- Секрет Django создаётся случайно **на ВМ** в root-only `/etc/dnd/app.env`. Terraform state не содержит его. Никогда не выводить env или metadata-токен; state и планы хранить закрыто.
- SQLite в именованном Docker volume нового стенда. `docker update --restart unless-stopped` для текущего стенда уже выполнено.
- ALB принимает только 80, backend 8080 доступен ALB, SSH — только admin_cidr. HTTP здесь соответствует учебному стенду; для реальных пользователей нужен HTTPS и домен. Не вводите реальные пароли в этом HTTP-демо.
- `systemctl status dnd.service`, `docker ps`, `curl http://127.0.0.1:8080/` на ВМ, ALB → Health checks.
- Переносимый шаблон рассчитан на первичное развёртывание; смена версии образов требует отдельного обновления ВМ/контейнера с сохранением базы и резервной копией. Не используйте `terraform destroy` на старом каталоге.

### 4. Monium (пункт 8)

На сервисном дашборде ALB выберите «Open in Monium», создайте собственную копию или дашборд с RPS, 5xx, latency p95/p99. Алерт: например 5xx RPS > 0.1 в течение 5 минут, состояние No data отдельно. Для теста привяжите согласованный e-mail канал и отправьте тестовое уведомление; не ухудшайте доступность стенда ради теста. Сохранить скриншот графиков и фактически полученного уведомления.

Официальные руководства: [Terraform](https://yandex.cloud/ru/docs/terraform/quickstart), [ALB](https://yandex.cloud/ru/docs/tutorials/web/application-load-balancer-website/terraform), [Registry](https://yandex.cloud/ru/docs/container-registry/operations/authentication), [Monium alert](https://yandex.cloud/ru/docs/monium/operations/alert/create-alert).
