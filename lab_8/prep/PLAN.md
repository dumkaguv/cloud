# ЛР8. Контейнеры и CI/CD — план подготовки

Дмитрий Головичихин, IA2403, Informatică aplicată. Регион `eu-central-1`. Уровень: продвинутый, задания 1–5 (базовой части нет).

> Статус на 28.11.2026: подготовлено **только локально**. В AWS ничего не создавалось, в репозиторий приложения ничего не записано, GitHub не трогался. Все результаты ниже, кроме раздела 10, — это план, а не факты. Отчёт пишется только после реального выполнения.

## 0. Что лежит в `prep/`

| Файл | Назначение | Куда переносить |
| --- | --- | --- |
| `docker/Dockerfile` | предлагаемый production-образ (Apache + mod_php, PHP 8.4, opcache, `APP_VERSION`) | `Dockerfile` в корне репозитория |
| `docker/.dockerignore` | исключает `.env`, `.git`, `docs/` (≈14 МБ скриншотов), CI-файлы, `vendor/` | `.dockerignore` |
| `docker/entrypoint.sh` | ожидание БД и схема — по переменным `DB_WAIT_SECONDS`, `RUN_MIGRATIONS` | `docker/entrypoint.sh` |
| `docker/php.ini`, `docker/vhost.conf`, `docker/apache-tuning.conf` | лимиты загрузки, opcache, логи в stdout, RemoteIP за ALB, пул prefork под 0,5 ГБ, keep-alive 65 с | `docker/` |
| `app-patches/apply-footer-version.sh` | добавляет `Version: <тег>` в подвал рядом с `Served by`, `LR8`, и `version` в ответ `/health` | запускается один раз против репозитория (после завершения ЛР7) |
| `ci/smoke-test.sh` | тест образа: контейнер + PostgreSQL во втором контейнере, `/health`, редирект на `/login`, регистрация через форму с CSRF, закрытые файлы, логи в stdout | `ci/smoke-test.sh` |
| `github/workflows/ci-cd.yml` | конвейер: test на каждый push/PR; на `main` — ECR → ревизия → миграция → ECS → проверка | `.github/workflows/ci-cd.yml` |
| `ecs/task-definition.json` | определение задачи (шаблон с `<ACCOUNT_ID>`, `<IMAGE_TAG>`) | `deploy/ecs/task-definition.json` |
| `iam/*.json` | доверие `ecs-tasks` (с `aws:SourceAccount`), секрет для роли выполнения, права роли задачи, доверие и политика роли GitHub OIDC | только для скриптов CloudShell (можно положить в `deploy/iam/`) |
| `ecr/lifecycle-policy.json` | хранить 10 последних образов, untagged — 1 день | для `01-ecr.sh` |
| `cloudshell/00-…99-*.sh` | пошаговые скрипты AWS CLI для CloudShell, вывод через `mask` (`sed 's/[0-9]\{12\}/<acct>/g'`) | загрузить zip-архивом в CloudShell |
| `local-build-test.sh` | локальная проверка: копия приложения во временную папку, сборка старого и нового Dockerfile, размеры, smoke-тест | запускать в Git Bash, когда Docker Desktop работает |

Секретов в файлах нет: номер аккаунта — `<ACCOUNT_ID>` (скрипты подставляют его из `aws sts get-caller-identity`), пароль БД вводится скрытым `read -s` прямо в Parameter Store.

## 1. Исходное состояние (после ЛР6, ЛР7 в работе)

- VPC `timecapsule-dev-vpc` 10.16.0.0/16: `public-a`/`public-b` (IGW), `private-a`/`private-b` **без NAT**.
- SG: `timecapsule-dev-alb-sg` (вход 80 из интернета, выход только TCP 80 в 10.16.0.0/16), `timecapsule-dev-app-sg`, `timecapsule-dev-rds-sg`.
- RDS `timecapsule-dev-rds` (PostgreSQL 18, db.t4g.micro, `rds.force_ssl=1`), имя `db.timecapsule.internal` в приватной зоне; останавливается расписанием в 23:00 (ЛР5).
- S3 `timecapsule-dev-uploads-dumkaguv`, DynamoDB `timecapsule-dev-sessions`, роль EC2 `timecapsule-dev-app-role` (политики `timecapsule-dev-app-s3`, `-app-sessions`, после ЛР7 `-app-events`).
- Целевая группа `timecapsule-dev-tg` (тип `instance`), ALB удалён, ASG `timecapsule-dev-asg` = 0/0/4, шаблон `timecapsule-dev-app-lt`, AMI `timecapsule-dev-app-lab6`.
- ЛР7 (другой агент): тема `timecapsule-dev-events`, `EVENTS_TOPIC_ARN`, политика `timecapsule-dev-app-events`, Lambda `timecapsule-dev-mailer`/`-opener`. В рабочей копии уже есть `src/events.php`: без `EVENTS_TOPIC_ARN` приложение работает «как раньше» (письма и открытие в запросе) — это удобно для CI.
- Приложение читает настройки через `config()` → сначала `getenv()`, затем `.env`. Значит, переменные окружения задачи ECS работают без `.env`.

## 2. Предлагаемые решения (обосновать в отчёте)

| Вопрос | Предложение | Почему / альтернатива |
| --- | --- | --- |
| Контейнер | один контейнер `php:8.4-apache` (mod_php) | PHP-FPM не говорит по HTTP; вариант nginx + php-fpm = два контейнера в задаче (общаются по `127.0.0.1:9000`), больше конфигурации, `clear_env` в FPM прячет переменные окружения. Apache проще и уже используется в `docker-compose.yml`. |
| PHP | 8.4 (как в задании) | `composer.json` фиксирует платформу 8.2, зависимости совместимы. Если smoke-тест на 8.4 даст ошибки — остаться на 8.3 (как сейчас). **Решить по результату локальной сборки.** |
| Тег образа | короткий хэш коммита (7 символов), ECR `IMMUTABLE` | один тег = один коммит, откат = старая ревизия задачи. `latest` перезаписывается: по нему не понять, что запущено, и ECS не увидит «новую» версию. |
| Версия в подвале | `ARG/ENV APP_VERSION` в образе, подвал `Version: …`, `/health` → `"version"` | версия — свойство образа, а не окружения: она не может разойтись с кодом. |
| Сеть задач | **публичные подсети `public-a`/`public-b`, `assignPublicIp=ENABLED`**, SG `timecapsule-dev-ecs-sg`: вход 80 только от ALB SG; выход 443 в интернет и 5432 только в RDS SG | без NAT задаче в приватной подсети нечем скачать образ из ECR, писать логи и читать параметр. NAT ≈ 0,052 USD/ч (+0,052 USD/ГБ) ≈ 38 USD/мес; интерфейсные endpoints (ecr.api, ecr.dkr, logs, ssm, sns × 2 AZ) ≈ 0,12 USD/ч. Публичный IPv4 — 0,005 USD/ч за задачу. Вход в задачу из интернета закрыт SG. |
| Пароль БД | SSM Parameter Store `SecureString` `/timecapsule/dev/db-password` (ключ `aws/ssm`), в определении задачи `secrets.valueFrom` | Standard-параметры бесплатны; Secrets Manager — 0,40 USD/мес за секрет, ротация здесь не нужна. Читает **роль выполнения** (`ssm:GetParameters` только на этот ARN). В консоли ECS видно только ARN, не значение. |
| Остальные настройки | `environment` в определении задачи (не секреты: `DB_HOST`, `S3_BUCKET`, `SESSIONS_TABLE`, `EVENTS_TOPIC_ARN`…) | `.env` в образе нет и не нужно. |
| Роли | `timecapsule-dev-ecs-execution-role` (AmazonECSTaskExecutionRolePolicy + inline `ssm:GetParameters`), `timecapsule-dev-ecs-task-role` (те же managed-политики, что у EC2-роли: `-app-s3`, `-app-sessions`, `-app-events`) | доверие только `ecs-tasks.amazonaws.com` с условием `aws:SourceAccount`/`aws:SourceArn`. Роль EC2 не подходит: её принимает только `ec2.amazonaws.com`. |
| Таблицы БД | **отдельная одноразовая задача ECS** `php bin/init-db.php` с новым образом **до** обновления сервиса (шаг конвейера и `07-ecs.sh`); в сервисе `RUN_MIGRATIONS=false` | один раз на выпуск, а не N раз при каждом старте задачи (параллельные `CREATE TABLE IF NOT EXISTS` в PostgreSQL могут падать на гонке); ошибка схемы останавливает выпуск до того, как пользователи увидят новый код; веб-задачи стартуют быстро. Схема должна быть обратно совместимой (expand → contract), потому что во время выпуска работают обе версии. Альтернатива попроще — оставить схему в `entrypoint` (`RUN_MIGRATIONS=true`). |
| Проверка здоровья | только ALB `/health` (код 200, каждые 10 с, healthy 2, unhealthy 3, timeout 5); grace period 60 с; без `healthCheck` контейнера | `/health` проверяет БД, это «готовность». Container health check с тем же `/health` при остановленной БД заставит ECS бесконечно перезапускать задачи. Минус: при остановленной БД ALB помечает задачи unhealthy и ECS их тоже заменяет — поэтому сначала БД, потом задачи. |
| Выпуск | rolling: `minimumHealthyPercent=100`, `maximumPercent=200`, circuit breaker + rollback; deregistration delay 30 с | старые задачи обслуживают запросы, пока новые не станут healthy → без простоя. Во время выпуска страницу отдают **и старая, и новая** версия (видно в подвале). |
| Логи | `awslogs` → `/ecs/timecapsule-dev-app`, хранение 7 дней, `mode=non-blocking` | Apache-логи в образе уже симлинки на stdout/stderr; запросы `/health` не пишутся в access log. |
| Кластер | `timecapsule-dev-cluster`, только Fargate, Container Insights выключен | Container Insights платный; для отчёта хватает событий сервиса и логов. |
| Конвейер | GitHub Actions: `test` (lint PHP 8.4, `composer validate`, `docker build`, smoke-тест с PostgreSQL 18) на push/PR; `deploy` только push в `main`: тот же протестированный образ (артефакт) → ECR → `register-task-definition` → миграция → `update-service` → **проверка, что PRIMARY = наша ревизия и `rolloutState=COMPLETED`** | без проверки «сервис стабилен» после отката circuit breaker тоже считается успехом — конвейер зелёный, а версия не выпущена (issue #494 у `amazon-ecs-deploy-task-definition`). AWS CLI вместо `amazon-ecs-deploy-task-definition` — прозрачнее и даёт шаг миграции между регистрацией и выпуском. |
| Права конвейера | OIDC-провайдер `token.actions.githubusercontent.com`, роль `timecapsule-dev-github-deploy`, `sub = repo:dumkaguv-cloud/timecapsule:ref:refs/heads/main`, `aud = sts.amazonaws.com` | ключей нет: GitHub выдаёт job’у подписанный JWT на минуты, STS меняет его на временные ключи роли. Политика: push только в `timecapsule-dev-app`, `UpdateService/DescribeServices` только на сервис, `RunTask` только для семейства в этом кластере, `iam:PassRole` только двух ролей задачи и только для `ecs-tasks`. `RegisterTaskDefinition` не поддерживает ограничение по ресурсу → `*`. |
| Секреты GitHub | secret `AWS_DEPLOY_ROLE_ARN` (ради маскировки номера аккаунта в публичных логах), variable `ECS_DEPLOY_ENABLED` | ключей AWS в настройках GitHub нет, как требует задание. |

## 3. Ресурсы ЛР8 и имена

Теги на всём: `Project=timecapsule`, `Environment=dev`, `Owner=dumkaguv`, `Lab=lab8`, `Name=<имя>`.

| Ресурс | Имя | Ключевые параметры | Скрипт |
| --- | --- | --- | --- |
| ECR | `timecapsule-dev-app` | private, `IMMUTABLE`, scan on push, AES256, lifecycle 10 образов | `01-ecr.sh` |
| Parameter Store | `/timecapsule/dev/db-password` | SecureString, `aws/ssm` | `03-ssm-db-password.sh` |
| IAM роль выполнения | `timecapsule-dev-ecs-execution-role` | AmazonECSTaskExecutionRolePolicy + inline `timecapsule-dev-ecs-execution-secrets` | `04-iam-ecs-roles.sh` |
| IAM роль задачи | `timecapsule-dev-ecs-task-role` | `timecapsule-dev-app-s3`, `-app-sessions`, `-app-events` (или inline `timecapsule-dev-ecs-task-access`) | `04-iam-ecs-roles.sh` |
| SG задач | `timecapsule-dev-ecs-sg` | in 80 ← alb-sg; out 443 → 0.0.0.0/0, 5432 → rds-sg; в rds-sg 5432 ← ecs-sg | `05-network.sh` |
| Целевая группа | `timecapsule-dev-ecs-tg` | **тип `ip`**, HTTP:80, `/health`, 10 с, 2/3, deregistration 30 с | `06-alb.sh` |
| ALB | `timecapsule-dev-alb` | internet-facing, `public-a` + `public-b`, SG `timecapsule-dev-alb-sg`, HTTP:80 → `timecapsule-dev-ecs-tg` | `06-alb.sh` |
| Журналы | `/ecs/timecapsule-dev-app` | 7 дней | `07-ecs.sh` |
| Кластер | `timecapsule-dev-cluster` | FARGATE (+ FARGATE_SPOT доступен), Insights off | `07-ecs.sh` |
| Определение задачи | `timecapsule-dev-app` | 0,25 vCPU / 0,5 ГБ, X86_64, awsvpc, контейнер `app:80` | `07-ecs.sh`, конвейер |
| Сервис | `timecapsule-dev-service` | 2 задачи, `public-a`+`public-b`, public IP, grace 60 с, 100/200 %, circuit breaker + rollback, propagate tags | `07-ecs.sh` |
| OIDC + роль конвейера | `token.actions.githubusercontent.com`, `timecapsule-dev-github-deploy` | inline `timecapsule-dev-github-deploy` | `08-github-oidc.sh` |
| Удаляются | ASG `timecapsule-dev-asg`, ЦГ `timecapsule-dev-tg` | по требованию задания 2 | `12-remove-asg.sh` |

## 4. План по заданиям

### Подготовка (до первого занятия в AWS)

1. Починить Docker Desktop (раздел 10) и выполнить `bash /d/labs/aws/lab_8/prep/local-build-test.sh`. Записать реальный размер образа и время сборки.
2. Дождаться, пока ЛР7 будет закоммичена в `dumkaguv-cloud/timecapsule` (иначе правки подвала и Dockerfile конфликтуют с работой над ЛР7).
3. Перенести файлы из таблицы раздела 0 в репозиторий, запустить `app-patches/apply-footer-version.sh`, добавить `.gitattributes` с `*.sh text eol=lf` (на этой машине `core.autocrlf=true`; CRLF в `entrypoint.sh` = «`/bin/sh^M: not found`», Dockerfile дополнительно срезает `\r`).
4. Проверить `docker compose up --build` (существующий `docker-compose.yml` работает с новым образом без изменений: `RUN_MIGRATIONS` и `DB_WAIT_SECONDS` по умолчанию как раньше). По желанию поднять `postgres:16-alpine` → `postgres:18-alpine`, как в RDS.

### Задание 1. Образ приложения

1. Локально: `docker build --platform linux/amd64 --build-arg APP_VERSION=$(git rev-parse --short HEAD) -t timecapsule:$(git rev-parse --short HEAD) .`, затем `bash ci/smoke-test.sh timecapsule:<tag> <tag>` (контейнер + PostgreSQL во втором контейнере), `docker image ls`, `docker history`.
2. CloudShell: загрузить `prep.zip`, `unzip prep.zip -d ~/lab8`, `cd ~/lab8/cloudshell`, `./01-ecr.sh`.
3. Первый образ в ECR — один из вариантов (**решить**):
   - A. `./02-build-push-cloudshell.sh` — собрать в CloudShell из публичного репозитория (нужен Docker в CloudShell; во Франкфурте он есть, но проверить `docker version`).
   - B. Сразу настроить `08-github-oidc.sh` + конвейер без `ECS_DEPLOY_ENABLED`: push в `main` → test → push в ECR, deploy-шаги пропускаются.
   - Локального AWS CLI на компьютере нет (`aws: command not found`), поэтому `docker push` с компьютера потребовал бы ключей доступа — не делаем.
4. Проверить: тег = короткий хэш, повторный push того же тега отклоняется (`ImageTagAlreadyExistsException`) — хороший скриншот к «теги неизменяемые»; scan on push выполнен.

**Доказательства:** скриншот терминала локальной сборки и smoke-теста (Git Bash, настоящий), `docker image ls` с размером; ECR → `timecapsule-dev-app` → Images (теги-хэши, `Immutable`, scan status).
**Вопрос «что меняется от версии к версии»:** код, `vendor/`, конфиги PHP/Apache, `APP_VERSION` — в образе; хост БД, имена бакета/таблицы/темы, пароль, роль, число задач — при запуске (определение задачи, Parameter Store, сервис). `latest` перезаписывается, по нему нельзя понять и повторить, что запущено, и откатиться.

### Задание 2. Приложение в ECS

Предусловие: `timecapsule-dev-rds` в состоянии `available`.

1. `./03-ssm-db-password.sh` — пароль пользователя `timecapsule` (вводится скрыто).
2. `./04-iam-ecs-roles.sh`, `./05-network.sh`, `./06-alb.sh` (записать `ALB_DNS`).
3. `./07-ecs.sh <tag>` — журнал, кластер, ревизия, одноразовая задача схемы (exit code 0 в выводе), сервис на 2 задачи, ожидание `services-stable`, затем `09-status.sh`.
4. `./12-remove-asg.sh` — удалить `timecapsule-dev-asg` и `timecapsule-dev-tg` (с подтверждением).
5. Проверка из задания: войти через `http://<ALB_DNS>/`, создать капсулу с вложением, в другой вкладке CloudShell `./10-watch.sh <ALB_DNS>`, затем `./11-stop-one-task.sh`. Обновлять страницу: вход и капсула на месте, другая задача отвечает, ECS поднимает замену (событие `has started 1 tasks`).

**Доказательства:** ECS → Service → Tasks (2 задачи, разные AZ, `RUNNING`, ревизия); Target group → Targets (2 IP, `healthy`, две AZ); Task definition → контейнер → Environment/Secrets (видно `valueFrom` ARN, не пароль — номер аккаунта закрыть); Parameter Store (SecureString, значение скрыто); вывод `09-status.sh` и `10-watch.sh` во время остановки задачи; страница с капсулой после остановки, другой `Served by`; события сервиса со stop/start.
**Вопросы:** задачи без состояния: данные в RDS, вложения в S3, сессии в DynamoDB, локальный диск задачи временный и ничего не хранит. Таблицы — в одноразовой задаче перед выпуском (почему — раздел 2).

### Задание 3. Конвейер CI/CD

1. `./08-github-oidc.sh` → secret `AWS_DEPLOY_ROLE_ARN`, variable `ECS_DEPLOY_ENABLED=true`.
2. В репозитории: `.github/workflows/ci-cd.yml`, `ci/smoke-test.sh`, `deploy/ecs/task-definition.json`; подвал уже с версией.
3. Открыть PR (запускается только `test`), затем merge/push в `main` → `test` → `deploy`. Во время выпуска: `10-watch.sh` + обновлять страницу в браузере (видно, как ответы переходят со старой версии на новую, ошибок нет).
4. Сделать видимое изменение (например, текст на странице), выпустить ещё раз — для защиты отработать этот же сценарий.

**Доказательства:** Actions → успешный run (граф `test → deploy`, шаги, summary с версией); страница с новой версией в подвале; вывод `10-watch.sh` с переходом версии; IAM → роль `timecapsule-dev-github-deploy` → Trust relationships (условие `sub` на `main`, номер закрыт); ECR с несколькими тегами.
**Вопросы:** ключи не нужны — OIDC (короткоживущий токен GitHub → `AssumeRoleWithWebIdentity` → временные ключи на ≤1 ч; роль принимает только `main` этого репозитория). Пользователь во время выпуска: без ошибок, часть ответов от старой версии, часть от новой, затем только новая (проверить фактом).

### Задание 4. Сломанный выпуск

- **Коммит 1 (не проходит тест):** например, поломать регистрацию (`$_POST['email']` → `$_POST['mail']` в `src/controllers/auth.php`) — smoke-тест упадёт на `POST /register`; или синтаксическая ошибка — упадёт `php -l`. Ожидание: run красный на `test`, `deploy` = skipped, в ECR и ECS ничего не изменилось, пользователь видит старую версию.
- **Коммит 2 (тесты проходят, `/health` в AWS — нет).** Предложение (реалистичная ошибка): `/health` дополнительно проверяет бакет, если задан `S3_BUCKET`:
  `if (config('S3_BUCKET') !== null) { storage_client()->headBucket(['Bucket' => storage_bucket()]); }`.
  В CI `S3_BUCKET` не задан → тест зелёный; в AWS `HeadBucket` требует `s3:ListBucket`, которого у роли задачи нет → 403 → `/health` = 500. Альтернатива «в лоб»: вернуть 500, если задан `ECS_CONTAINER_METADATA_URI_V4` (его Fargate ставит сам). Ожидание: миграция проходит, новые задачи стартуют, но не становятся healthy → ALB не шлёт им запросы → старые задачи продолжают отвечать → после нескольких неудачных задач circuit breaker откатывает сервис на прежнюю ревизию; наш шаг проверки завершает run **ошибкой** «Release … was NOT deployed». (С официальным action и `wait-for-service-stability` run мог бы быть зелёным — см. issue #494; упомянуть.)
- Затем `git revert` обоих коммитов → зелёный выпуск.
- Следить: `09-status.sh` (deployments `FAILED`/`ROLLBACK`, `failedTasks`), события сервиса, журнал задачи в CloudWatch, `10-watch.sh` (всё время старая версия, код 200).

**Доказательства:** run, остановленный на `test`; run, упавший на шаге проверки выпуска; события сервиса с `deployment failed`/`rolling back` (консоль, вкладка Deployments/Events); Target group с `unhealthy` целями новой ревизии; `10-watch.sh`.

### Задание 5. Архитектура и ADR

- Схема `docs/lab8/architecture.svg` на базе ЛР7: GitHub → Actions (OIDC) → ECR; ALB в `public-a/b` → 2 задачи Fargate (SG ecs-sg) в `public-a/b` → RDS в приватных подсетях по `db.timecapsule.internal`; S3, DynamoDB, SNS → SQS → Lambda (ЛР7); Parameter Store; CloudWatch Logs. ASG/AMI убрать.
- `docs/adr/0007-compute-platform.md` по шаблону ADR-0005 (Статус, Дата, Контекст, Рассмотренные варианты, Решение, Последствия). Варианты: ASG + AMI (ЛР6), ECS на Fargate, ECS на EC2 (можно добавить App Runner/Lambda как отвергнутые). В «Последствиях» — стоимость в месяц (раздел 6), выпуск (push → конвейер → rolling), откат (circuit breaker автоматически; вручную — `update-service` на прежнюю ревизию, образы с неизменяемыми тегами хранятся в ECR).

### Отчёт

`docs/lab8/README.md` в репозитории приложения (и копия в `D:\labs\aws\lab_8\README.md` для сдачи, как в ЛР6). Шапка как в ЛР6 (ФИО, группа, специальность, уровень, репозиторий, регион). Ссылки: `Dockerfile`, `.github/workflows/ci-cd.yml`, схема, ADR-0007. Ответы на вопросы заданий и контрольные вопросы — по 2–4 предложения.

## 5. Чек-лист скриншотов

Под каждым изображением — курсивная подпись «Рисунок N.M. …» (за отсутствие видимых подписей и за «нарисованные» терминалы в ЛР3 снимали баллы). Терминал — только настоящие скриншоты CloudShell/Git Bash; номер аккаунта — через `mask` или плашка `<account>`.

| № | Что | Задание |
| --- | --- | --- |
| 1 | Git Bash: `docker build` + `smoke-test.sh` → `SMOKE TEST PASSED`, `docker image ls` | 1 |
| 2 | ECR: образы с тегами-хэшами, `Immutable`, scan | 1 (обязательно) |
| 3 | CloudShell: попытка повторного push того же тега → отказ (по желанию) | 1 |
| 4 | Parameter Store: параметр SecureString (без значения) | 2 |
| 5 | Определение задачи: роли, `secrets` (ARN, номер закрыт) | 2 |
| 6 | Сервис: 2 задачи `RUNNING` в двух AZ | 2 (обязательно) |
| 7 | Целевая группа типа IP: 2 healthy | 2 |
| 8 | Приложение: капсула с вложением, `Served by` + версия в подвале | 2, 3 (обязательно) |
| 9 | `11-stop-one-task.sh` + `10-watch.sh` + страница после остановки (вход сохранён) | 2 |
| 10 | Удалённая ASG (Auto Scaling groups: 0) | 2 |
| 11 | Trust policy роли конвейера (`sub` = main) | 3 |
| 12 | Успешный run конвейера (граф + шаги) | 3 (обязательно) |
| 13 | `10-watch.sh` во время выпуска: переход версии | 3 |
| 14 | Run, остановленный на тесте | 4 (обязательно) |
| 15 | Run, упавший на проверке выпуска + события сервиса с откатом | 4 (обязательно) |
| 16 | Схема архитектуры | 5 |
| 17 | Итог: desired 0, ALB удалён | завершение |

## 6. Стоимость (eu-central-1, on-demand, ориентировочно — сверить с pricing-страницами при написании ADR)

| Позиция | Цена | 2 задачи / в час | 24/7 в месяц (730 ч) |
| --- | --- | --- | --- |
| Fargate 0,25 vCPU + 0,5 ГБ, Linux x86 | ≈0,04656 USD vCPU-ч, ≈0,00511 USD ГБ-ч → ≈0,0142 USD/задача-ч | ≈0,028 | ≈20,7 |
| ALB | ≈0,027 USD/ч + LCU (≈0,008 USD/LCU-ч) | ≈0,027 | ≈19,7 + LCU |
| Публичные IPv4 (2 задачи + 2 узла ALB) | 0,005 USD/ч за адрес | 0,020 | ≈14,6 |
| ECR | 0,10 USD/ГБ-мес (размер образа — после сборки) | — | центы |
| CloudWatch Logs | ≈0,63 USD/ГБ приёма, health не логируется | — | центы |
| Parameter Store Standard | бесплатно | — | 0 |
| GitHub Actions | публичный репозиторий бесплатно | — | 0 |
| **Итого без RDS** | | **≈0,075–0,08 USD/ч** (совпадает с оценкой задания) | **≈55 USD** |

Для ADR: ASG из 2 × t3.micro (≈0,012 USD/ч) + EBS + ALB + IPv4 ≈ 17,5 + ~1,5 + 19,7 + 14,6 ≈ 53 USD/мес; ECS на EC2 — те же EC2 + ALB, но плюс обслуживание ОС/агента и ограничения ENI у t3.micro в режиме `awsvpc`; Fargate Spot для dev — до ~70 % дешевле задач, но задачу могут забрать. Учебная сессия ~3 ч ≈ 0,25 USD + RDS. Главная экономия — `90-pause.sh` в конце каждого занятия.

## 7. Открытые вопросы — решить студенту

1. **Подсети задач:** публичные с публичным IP (предложено) или приватные + NAT/endpoints (дороже)? Если публичные — объяснить в отчёте, почему это безопасно (SG).
2. **Откуда взять пароль пользователя `timecapsule` для Parameter Store?** Из своего хранилища паролей или задать новый (`ALTER USER` через bastion) — но тогда обновить его и в Lambda ЛР7 (`mailer`/`opener` подключаются к той же БД). Стоит ли перевести и Lambda на этот же параметр?
3. **Схема БД:** одноразовая задача в конвейере (предложено) или в `entrypoint` при старте каждой задачи (проще)?
4. **PHP 8.4 или 8.3?** — по результату локальной сборки и smoke-теста.
5. **Как попадёт в ECR первый образ:** сборка в CloudShell (вариант A) или конвейер без деплоя (вариант B)?
6. **Роль задачи:** прикрепить существующие managed-политики ЛР4/6/7 (предложено) или отдельная inline-политика (`iam/task-role-policy.json`)?
7. **SG задач:** новая `timecapsule-dev-ecs-sg` (предложено) или переиспользовать `timecapsule-dev-app-sg` (у неё уже есть доступ к RDS, но лишний SSH от bastion)?
8. **Что делать с остатками ЛР6:** шаблон `timecapsule-dev-app-lt`, AMI `timecapsule-dev-app-lab6` + снапшот (платный), `timecapsule-dev-app-sg`, EC2 `app-server`/`db-server` — удалить сейчас или после защиты?
9. **Сломанный коммит 2:** проверка S3 в `/health` (реалистично) или явная поломка по `ECS_CONTAINER_METADATA_URI_V4` (проще объяснить)?
10. **Хранить ли шаблон определения задачи в репозитории** (предложено, `deploy/ecs/task-definition.json`, без номера аккаунта) или брать текущую ревизию из ECS (`describe-task-definition`) и менять только образ?
11. **Публичный ли репозиторий** `dumkaguv-cloud/timecapsule`? От этого зависят бесплатные минуты Actions и то, что журналы конвейера видны всем (маскировка номера обязательна).
12. **FARGATE или FARGATE_SPOT** для dev-сервиса?
13. Как совместить с расписаниями ЛР5/ЛР7 (ночная остановка RDS в 23:00, `opener` раз в минуту) — заканчивать занятия до 23:00 или ставить desired 0 раньше.

## 8. Риски

- **Docker Desktop на этой машине не запускается** (раздел 10) — без него нет задания 1 локально.
- **БД остановлена → `/health` = 500 → все задачи unhealthy → ECS заменяет их по кругу** (и круг событий в сервисе). Порядок: RDS → ALB → desired 2 (`91-resume.sh`); в конце — desired 0 до 23:00.
- **Circuit breaker «молча» откатывает:** без шага проверки конвейер может быть зелёным, а версия не выпущена — проверка есть, но её надо продемонстрировать.
- **OIDC `sub` не совпал** (`environment:` в job, tag, PR) → `Not authorized to perform sts:AssumeRoleWithWebIdentity`. В workflow `environment` не используется, deploy только на push в `main`.
- **`iam:PassRole`** — в политике конвейера обе роли и только для `ecs-tasks`; при переименовании ролей обновить.
- **Публичные логи Actions:** номер аккаунта маскируется (`mask-aws-account-id`, `::add-mask::`, `sed`); не печатать ARN целиком.
- **Неизменяемые теги:** повторный запуск того же коммита не может перезаписать образ — workflow это обрабатывает (пропуск push).
- **Архитектура образа:** только `linux/amd64` + `runtimePlatform X86_64`; на Windows/amd64 совпадает.
- **Две версии одновременно во время выпуска:** изменения схемы только обратно совместимые.
- **Free plan аккаунта:** перед созданием проверить, что Fargate/ECR доступны и сколько кредитов осталось; RDS-ограничения из ЛР5 остаются.
- **Конфликт с ЛР7:** правки подвала, `/health`, Dockerfile делать после коммита ЛР7; метку `LR7` в подвале заменить на `LR8` только тогда.
- **Keep-alive и 502:** Apache keep-alive 65 с > idle timeout ALB 60 с; если при выпуске всё же будут 502 — смотреть deregistration delay и `stopTimeout`.
- **`variables_order` в php.ini-production = `GPCS`** (без `$_ENV`): код читает `getenv()` первым, поэтому должно работать; подтверждается smoke-тестом (подключение к БД по переменным окружения).

## 9. Контрольные вопросы — опорные пункты (ответы писать после выполнения)

1. Путь `git push` → задача: push → Actions `test` (lint, build, smoke) → `deploy`: OIDC → push образа в ECR → новая ревизия → миграция → `update-service` → ECS запускает новые задачи → ALB `/health` → регистрирует как healthy → старые задачи draining 30 с → остановка. Где может остановиться: тест, OIDC/права, push (immutable), миграция, `CannotPullContainerError`/секрет при старте, `/health` → circuit breaker → откат, проверка выпуска.
2. ЛР2/ЛР6 → ЛР8: ECS сам держит число задач, заменяет упавшие, распределяет по зонам, регистрирует в ALB, делает rolling update и откат; конвейер заменил ручной `scp`/AMI. За студентом: Dockerfile и образ, определение задачи (CPU/память, переменные), сеть/SG, IAM, схема БД, тесты, стоимость, данные (RDS, S3, DynamoDB).

## 10. Проверка Dockerfile и результат локальной сборки

### Разбор текущего `Dockerfile` (репозиторий, рабочая копия 28.11)

Хорошо: многоступенчатая сборка с `composer:2` и `--no-dev`; `vendor/` и `.env` не попадают из контекста; Apache отдаёт только `public/`; логи Apache в образе `php:*-apache` уже идут в stdout/stderr.

Что улучшено в предложении:
1. `.dockerignore` не исключает `docs/` (~14 МБ скриншотов), `.github`, `docker-compose.yml`, будущие `ci/`, `tests/` → всё это попадает в образ через `COPY . .`.
2. В финальном образе остаётся `libpq-dev` (заголовки и dev-пакеты) → пересобрано с удалением build-зависимостей, остаётся только `libpq5`.
3. Нет opcache и `php.ini-production`; `expose_php` включён (заголовок `X-Powered-By`).
4. `entrypoint.sh` при каждом старте ждёт БД до 60 с, выходит с кодом 1 и всегда выполняет схему → в ECS N задач параллельно выполняют DDL, а при остановленной БД задачи падают в цикл. Теперь `DB_WAIT_SECONDS` и `RUN_MIGRATIONS` управляются переменными (по умолчанию как раньше — для `docker compose`).
5. `chown -R storage` выполнялся при каждом старте от root → перенесён в сборку; код принадлежит root и только читается `www-data`.
6. Нет версии образа → `ARG/ENV APP_VERSION` + OCI-метки.
7. `a2enmod rewrite` не нужен (`FallbackResource` — это mod_dir).
8. Apache по умолчанию: 150 процессов prefork (не влезут в 512 МБ и могут исчерпать подключения к RDS), keep-alive 5 с < 60 с ALB (риск 502), IP клиента в логах = IP ALB, предупреждение `ServerName`, `ServerTokens OS` → `apache-tuning.conf`.
9. `/health` спамит access log (каждые 10 с от каждого узла ALB) → исключён.
10. CRLF в `entrypoint.sh` при `core.autocrlf=true` → `.gitattributes` + `sed 's/\r$//'` в сборке.
11. Базовый образ `php:8.3-apache` → `php:8.4-apache` (как в задании; под вопросом, п. 4 раздела 7).

### Результат локальной сборки — **НЕ ВЫПОЛНЕНА**

- `docker version`: клиент 29.7.2 есть, демон недоступен (`npipe:////./pipe/dockerDesktopLinuxEngine` не найден).
- Docker Desktop 4.88.1 был запущен, но backend падает сразу при старте: `starting services: initializing Ingest server: listening on unix://C:/Users/golov/AppData/Local/Docker/run/sailor-ingest.sock: remove …sailor-ingest.sock: The file cannot be accessed by the system.` В `%LOCALAPPDATA%\Docker\run\` лежат «битые» файлы сокетов от 10.11 (`sailor-ingest.sock`, `dockerInference`, `dockerEthernetVfkit`). Docker Desktop показал окно ошибки (`Quit` / `Reset to factory defaults`). WSL-дистрибутив `docker-desktop` — `Stopped`.
- Файлы вне `prep/` я не трогал. Как починить (сделать вручную): закрыть Docker Desktop (`Quit`), удалить `%LOCALAPPDATA%\Docker\run\sailor-ingest.sock` (и при необходимости остальные битые файлы в этой папке; если не удаляются — перезагрузка Windows и повторить), запустить Docker Desktop. `Reset to factory defaults` — крайний вариант, он удаляет все локальные образы и тома.
- После этого: `bash /d/labs/aws/lab_8/prep/local-build-test.sh` — соберёт старый и новый Dockerfile из копии приложения, покажет размеры, модули PHP, `apache2ctl -t` и прогонит smoke-тест. Результат записать сюда.

Что проверено без Docker: `php -l` (PHP 8.5.2 локально) по 28 PHP-файлам приложения без `vendor/` — ошибок нет; `sh -n`/`bash -n` для всех скриптов в `prep/` — ошибок нет; все JSON в `prep/` разбираются; патч подвала/`/health` проверен на копии файлов (`php -l` без ошибок, повторный запуск ничего не меняет). YAML workflow синтаксическим анализатором не проверен (нет парсера локально) — его проверит GitHub при первом push.
