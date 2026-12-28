# Self-hosted edition

Runs AI Interview Tutor for one organization on one server. You need the three open repositories, an AI provider key and a mail server. You need no AWS account and no access to a closed repository.

| Topic | |
| --- | --- |
| [What you get](#what-you-get) | The difference between the editions |
| [Install](#install) | From an empty server to the first interview report |
| [Back up](#back-up) and [restore](#restore) | The database, the CV files and the settings |
| [Upgrade](#upgrade) | A new version, or the move from the development stack |
| [Settings](#settings) | AI provider, mail, storage |

## What you get

| | Self-hosted edition | Paid modules |
| --- | --- | --- |
| Interviews, reports, history and CV analysis | Yes | Yes |
| One organization with members, roles and its own templates | Yes | Yes |
| Limits | The usage is counted, never limited | By plan |
| Assignments with a due date and their results for managers | No | Yes |
| Insights about the training of the organization | No | Yes |

An installation has one organization. The server refuses a second one, also when two people create it at the same moment. Every account has a personal workspace too, and accounts outside the organization are possible: anybody who can open the address can sign up. Keep the address inside your network if that is not what you want.

The licence of future versions is not decided yet. The files under `LICENSE` in the repositories apply to the versions that contain them.

## Install

### Requirements

- A Linux server with a 64-bit processor, 8 GB of memory and 40 GB of free disk space. The CV analysis alone may use 4 GB of memory.
- Docker with the Compose plugin 2.24.4 or newer, Git, Bash, OpenSSL and Python 3.11 or newer.
- For access from other machines: a host name and a reverse proxy with a certificate, see [HTTPS](#https).
- Outgoing access to your AI provider and mail server. The build needs Docker Hub, PyPI, the npm registry and the Debian mirrors. The first CV downloads the models of Docling from huggingface.co.

### 1. Get the code and build the images

No ready images are published yet, so build them. It takes about half an hour.

```bash
git clone https://github.com/fedorakooo/AI-Interview-Tutor-Backend.git
git clone https://github.com/fedorakooo/AI-Interview-Tutor-Frontend.git
git clone https://github.com/fedorakooo/AI-Interview-Tutor-Infra.git
cd AI-Interview-Tutor-Infra/self-hosted
./build.sh 1.0.0
```

The version is a name that you choose. It becomes the tag of all images, and each image has a label with its commit. The script also checks that no image holds a paid module.

### 2. Write the settings

Give the address that people will open, and the version:

```bash
./configure.sh https://interview.example.com 1.0.0
```

For a trial on the same machine use `http://localhost:8080`. The script writes `.env` with new random passwords and a new key pair. Nothing has a default password.

Open `.env` and fill in the first part: the key of the [AI provider](#ai-provider) and the [mail server](#mail). **Keep a copy of this file in a safe place.** Without it a backup cannot be used.

### 3. Start

```bash
./stack.sh up -d --wait
```

The command returns when everything is healthy. The migrations of the database run before the applications start. Check the gateway with the port of your address, or 8080:

```bash
curl --fail http://127.0.0.1:8080/health
```

If a service does not start, `./stack.sh ps -a` shows which one and `./stack.sh logs <service>` shows why. A mail or AI setting that is missing appears there with its name. The gateway leaves out the reasons of failed requests, because they would contain the tokens of links. [Troubleshooting](../README.md#troubleshooting) says how to read its access log.

### 4. Create the first administrator

Open the address, sign up, and open the link in the email. Then give this account the role of an administrator with its username:

```bash
./stack.sh exec platform-core python -m platform_core.make_administrator <username>
```

Sign in again, because the old session ends. An administrator can find and block accounts. No page of the application gives this role, so nobody can take it without access to the server.

### 5. Create the organization

Create the organization in the web application **before you share the address**: the first person who creates one owns it. Then invite the members by email.

Start an interview, answer the questions, and the report appears in the history. This proves that the AI provider works.

### HTTPS

The gateway listens only on `127.0.0.1`, on the port `GATEWAY_HTTP_PORT` (8080). Put a reverse proxy with a certificate on the same server in front of it. Browsers keep the session only over HTTPS, except on `localhost`. The proxy must pass WebSockets on and set `X-Forwarded-For`. An example for Caddy, which does both by itself and gets the certificate:

```text
interview.example.com {
    reverse_proxy 127.0.0.1:8080
}
```

## Back up

A complete backup has three parts from the same moment:

| Part | Command |
| --- | --- |
| Settings and keys | Copy `.env` |
| Database | `./stack.sh ops backup <file>` |
| CV files | `./stack.sh ops files save <file.tar>` |

```bash
./stack.sh stop gateway
./stack.sh ops backup ~/backup/database.dump --check
./stack.sh ops files save ~/backup/files.tar
cp .env ~/backup/settings.env
./stack.sh up -d --wait
```

`--check` restores the copy next to the original and compares all tables. A background task can change a row in that time; repeat the command then. The files hold personal data and passwords: encrypt them, keep them on another machine and delete them after your retention period.

Redis and RabbitMQ are not in the backup. Jobs that wait in them at the moment of the backup are lost after a restore: a CV can stay without an analysis, and an email can be missing.

## Restore

On a new server, do step 1 of the installation with the version of the backup, and put `settings.env` back as `.env` before the first start. On the same server start with the first command. The restore keeps the replaced database under another name and prints the command that deletes it.

```bash
./stack.sh stop
./stack.sh up -d --wait postgres
./stack.sh ops restore ~/backup/database.dump --yes
./stack.sh up -d --wait
./stack.sh ops files restore ~/backup/files.tar
```

## Upgrade

Make a [backup](#back-up) first. A migration cannot always be undone, so the way back is the backup with the old images.

```bash
git -C ../../AI-Interview-Tutor-Backend pull
git -C ../../AI-Interview-Tutor-Frontend pull
git -C .. pull
./build.sh 1.1.0
```

Set `APP_VERSION=1.1.0` in `.env`, compare `.env` with the settings that `configure.sh` writes now, and start:

```bash
./stack.sh up -d --wait --remove-orphans
```

The data is in Docker volumes, so it stays. **`./stack.sh down --volumes` deletes it.**

To go back: set the old `APP_VERSION`, check out the old commits of the three repositories, and [restore](#restore) the backup.

### From the development stack of the Backend

An installation that runs `docker-compose.yaml` of the Backend has its files in LocalStack, an emulator for development. This moves it here. Read [the notes on the hiring flow](https://github.com/fedorakooo/AI-Interview-Tutor-Backend/blob/dev/README.md#update-from-a-version-with-the-hiring-flow) first: its data is deleted.

1. Get the code and build the images, as in step 1 above. **Leave the old stack running and do not restart it:** LocalStack loses the CV files with a restart. The analysed data of the CVs is in the database and stays.
2. Write the settings. `--from` takes over the passwords, which belong to the old volumes, the key pair and the AI settings. `--project` is `ai-interview-tutor`, or `interview-tutor-infra` when the old stack ran with the gateway of this repository. Then fill in the mail server.

   ```bash
   ./configure.sh https://interview.example.com 1.0.0 --project ai-interview-tutor --from ../../AI-Interview-Tutor-Backend/.env
   ```

3. Save the data and stop the old stack. `ops files save` prints the number of files. Zero means that LocalStack has lost them before, and only the analysed data can be moved.

   ```bash
   ./stack.sh ops backup ~/backup/database.dump --check
   ./stack.sh ops files save ~/backup/files.tar
   ./stack.sh --profile localstack down --remove-orphans
   ```

4. Start PostgreSQL. A database from before the role `core_service` needs it once, and a repeated run does no harm:

   ```bash
   ./stack.sh up -d --wait postgres
   ./stack.sh exec -T postgres bash -s < ../../AI-Interview-Tutor-Backend/infra/postgres/add-core-service-role.sh
   ```

5. Start the rest and put the files into the new storage:

   ```bash
   ./stack.sh up -d --wait
   ./stack.sh ops files restore ~/backup/files.tar
   ```

If the old installation has more than one organization, all of them stay and work. Only a new one is refused.

## Settings

`./stack.sh up -d --wait` applies a change of `.env`. The passwords of PostgreSQL are used only when its volume is created, so a new value in `.env` does not change them.

Put your own changes of the services into `compose.override.yaml` next to `compose.yaml`. Git ignores it.

### AI provider

The key is yours, and the provider bills you directly. The answers of the interviews and the text of the CVs go to this provider.

| Provider | Settings |
| --- | --- |
| OpenAI | `OPENAI_API_KEY`, `AI_MODELS=openai:<model>`, `LLM_PROVIDER=openai`, `OPENAI_LLM__MODEL` |
| OpenRouter | `OPENROUTER_API_KEY`, `AI_MODELS=openrouter:<model>`, `LLM_PROVIDER=openrouter`, `OPENROUTER_LLM__MODEL` |
| Google | `GOOGLE_API_KEY`, `AI_MODELS=google:<model>`, `LLM_PROVIDER=google`, `GOOGLE_LLM__MODEL` |
| Your own server with the API of OpenAI | As OpenAI, with `OPENAI_BASE_URL=https://<server>/v1`. It must support the Responses API and structured output |

`AI_MODELS` is used for the interview, the reports, the quizzes and the drafts. With OpenRouter, `OPENROUTER_DATA_COLLECTION=deny` leaves out the providers that store your data or train on it, and `OPENROUTER_ZDR=true` leaves only the ones with zero data retention. Set the single variables below it in `.env` to use different models.

### Mail

| Setting | Meaning |
| --- | --- |
| `SMTP_HOST`, `SMTP_SENDER_EMAIL` | Required |
| `SMTP_SECURITY` | `starttls`: the connection must change to TLS, port 587. `tls`: TLS from the start, port 465. `none`: no encryption, port 25, only for a relay in your own network |
| `SMTP_PORT` | Only for another port than the usual one |
| `SMTP_USER`, `SMTP_PASSWORD` | Both or none. Refused with `SMTP_SECURITY=none` |

The certificate of the server is checked. For a certificate authority of your own, mount its certificate into `notification-service` and set `SSL_CERT_FILE` there in `compose.override.yaml`. `EMAIL_PROVIDER=ses` with `SES_*` uses AWS SES instead.

### Storage

The CV files are in SeaweedFS (Apache License 2.0), in the volume `storage_data`. It is reachable only for the two services that need it. Another S3-compatible storage works too: remove `storage` from `COMPOSE_PROFILES`, set `S3_ENDPOINT_URL`, `S3_ACCESS_KEY`, `S3_SECRET_ACCESS_KEY`, `S3_BUCKET_NAME` and `S3_REGION_NAME`, and create the bucket yourself. To move existing files, save them with `ops files save` before the change and restore them after it.

We do not recommend MinIO for a new installation: its repository was archived in 2026 and gets no more fixes.
