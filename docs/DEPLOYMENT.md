# Deployment

How Scenivora runs in production, and what to do next. Start at **Status** when you've lost track.

**This repository is public.** Never write the server's IP address, a password or a key in this
file. The IP and hostname are in netcup's email and the Server Control Panel (SCP).

## Status

Last updated: 2026-12-22

- [x] Server ordered (netcup VPS, Ubuntu 24.04)
- [x] SSH key for the owner; password login turned off
- [x] Docker, 4 GB swap, automatic security updates
- [x] Deployment files written, and tested on the server with a throwaway copy (a real render)
- [x] Deployment files committed and on `main`
- [x] API keys copied to the server ([First deploy](#first-deploy), step 1)
- [x] First deploy (2026-12-22, `main` at 88be382), on a temporary address
- [x] Status page (Beszel)
- [ ] Accounts made for both partners
- [ ] Partner's SSH key added
- [ ] Automatic backups stored off the server. Postponed on 2026-12-23: not even in testing yet.
      Set them up before real projects go on the server
- [x] Domain connected: `scenivora.com` and `status.scenivora.com` (2026-12-24)
- [ ] YouTube callback address added in Google Cloud

## Decisions

| Decision | Why |
| --- | --- |
| Docker Compose on one server, no Kamal | Fewest moving parts: no extra gem, no image registry, no Docker on the Mac |
| Four containers: web, jobs, db, caddy | The app, its worker, PostgreSQL 17, and HTTPS |
| Beszel for the status page (2 more small containers) | Shows the load like Railway does. Portainer would let anyone who got in control the server; Coolify is too heavy for it |
| No firewall | Owner's choice, to keep it simple. Only ports 22, 80 and 443 listen, and the database has no public port. Don't add `ports:` to `db` |
| SSH keys only | Without a firewall, a guessable password was the weakest point |
| Sign-ups closed (`SIGNUPS=closed`) | Two users for now, and every video spends money on our API keys |
| One render at a time (the `render` queue) | The server has 2 cores and 4 GB of memory |

## The server

Ubuntu 24.04, 2 cores, 3.8 GB of memory, 4 GB of swap, 62 GB of disk, x86-64.

**Measured 2026-12-21:** a 72-second 1080p video of 12 still pictures rendered in 222 seconds, about
3 times its length, so expect roughly 30 minutes for a 10-minute video. The worker peaked at 0.9 GB.
If renders feel too slow, move to a plan with more cores.

| Path on the server | What it is |
| --- | --- |
| `/srv/scenivora/.env.production` | All settings and keys. Not in git and not backed up: keep the values in a password manager |
| `/srv/scenivora/.env.beszel` | The status page's first login (`USER_EMAIL`, `USER_PASSWORD`) and its agent's `KEY` |
| `/srv/scenivora/app` | The deployed code. Replaced on each deploy, so never edit it there |
| `/srv/scenivora/app.old` | The code before the last deploy |
| Docker volume `scenivora_postgres` | The databases |
| Docker volume `scenivora_storage` | Uploads, pictures, voices and videos |

**Never reinstall the server's image in netcup's panel.** It wipes everything. The panel shows only the
server, never the app: to see if the app is running, open the site or run `dc ps`.

**Never run `docker compose down -v`.** The `-v` deletes both volumes, which is everything.

## SSH access

Each partner has their own key and login, and never shares the private file (the one without `.pub`).

1. Make a key: `ssh-keygen -t ed25519 -f ~/.ssh/scenivora_netcup`
2. Add this to `~/.ssh/config`, with the real IP address and your own user name:

   ```
   Host scenivora
     HostName <server IP>
     User <your user>
     IdentityFile ~/.ssh/scenivora_netcup
     IdentitiesOnly yes
   ```

3. Send the `.pub` file to someone who already has access, to add to the server.

After that, `ssh scenivora` logs in, and `bin/deploy` works. If everyone is locked out, use the
console in netcup's SCP.

## First deploy

1. Copy the keys from the Mac's `.env` to the server. This prints nothing. Run it once, from the repo:

   ```
   { grep -E '^(OPENAI|PIXABAY|DEEPINFRA|RUNWARE|GOOGLE_OAUTH|IMAGE_PROVIDER)[A-Z_]*=' .env | sed -E 's/= +/=/; s/ +$//'; echo "RAILS_MASTER_KEY=$(cat config/master.key)"; } | ssh scenivora 'cat >> /srv/scenivora/.env.production'
   ```

   Check the names only: `ssh scenivora 'cut -d= -f1 /srv/scenivora/.env.production'`
2. Run `bin/deploy`.
3. Make the accounts, below, and sign in.

## Deploying a change

1. `git checkout main && git pull`
2. Merge the change into `main`, with `bin/rails test` passing.
3. `git push`
4. `bin/deploy`, from the project folder on the Mac.

It deploys the last commit of your local `main`, so pull first. Uncommitted work is never deployed.
It builds on the server (about 2 minutes the first time), migrates the databases and restarts the app
and the worker. It refuses while a job is running, because a restart would leave that project stuck;
`FORCE=1 bin/deploy` does it anyway.

| Task | Command (on the Mac) |
| --- | --- |
| Deploy the latest `main` | `bin/deploy` |
| Go back to an older version | `bin/deploy <commit>`, e.g. `bin/deploy 88be382`. Doesn't undo database migrations |
| Which version is live? | `ssh scenivora 'cat /srv/scenivora/app/REVISION'` |
| Is everything running? | `ssh scenivora 'docker ps'` |
| Restart the worker | `ssh scenivora 'docker restart scenivora-jobs-1'` |
| Restart the website | `ssh scenivora 'docker restart scenivora-web-1'` |

The containers are `scenivora-web-1` (website), `scenivora-jobs-1` (worker), `scenivora-db-1`
(database), `scenivora-caddy-1` (HTTPS), and `scenivora-beszel-1` and `scenivora-beszel-agent-1`
(status page).

## Records in the database

The built-in tasks, from the Mac. Passwords are shown once:

```
ssh scenivora 'docker exec scenivora-web-1 bin/rails "users:password[EMAIL]"'      # make a user, or reset their password
ssh scenivora 'docker exec scenivora-web-1 bin/rails "admin:create[EMAIL]"'        # make an admin (/admin/sign_in)
ssh scenivora 'docker exec scenivora-web-1 bin/rails "credits:grant[EMAIL,500]"'   # give credits
```

Anything else, in the Rails console:

```
ssh -t scenivora 'docker exec -it scenivora-web-1 bin/rails console'
```

```ruby
User.count                                  # how many users
User.pluck(:email)                          # their emails
Project.last                                # the newest project
u = User.find_by(email: "EMAIL")
u.update!(credits_balance: 100)             # change a record
exit
```

**This is the live data.** `update!`, `destroy` and `delete` take effect at once, with no undo. Look
before you change anything, and take a backup first ([Backups](#backups)).

To look without changing anything, use the database itself (`\dt` lists the tables, `\q` leaves):

```
ssh -t scenivora 'docker exec -it scenivora-db-1 psql -U scenivora scenivora_production'
```

## Logs and failed jobs

**Easiest:** the Admin dashboard's **Jobs** page (`https://<APP_HOST>/admin/jobs`) lists failed jobs
with their error, and has a **Retry** button. A project that failed also shows why on its own page.

Live logs, from the Mac (`Ctrl + C` stops):

```
ssh -t scenivora 'docker logs -f --tail 100 scenivora-jobs-1'   # worker: research, voices, pictures, renders
ssh -t scenivora 'docker logs -f --tail 100 scenivora-web-1'    # website: requests and page errors
```

Only the errors of the last day:

```
ssh scenivora 'docker logs --since 24h scenivora-jobs-1 2>&1 | grep -iE "error|fail" | tail -30'
```

In the Rails console:

```ruby
SolidQueue::FailedExecution.count
SolidQueue::FailedExecution.last.error      # the last error
```

## Everyday commands on the server

The same, logged in to the server. Log in and go to the app first:

```
ssh scenivora
cd /srv/scenivora/app
alias dc='docker compose --env-file ../.env.production'
```

| Task | Command |
| --- | --- |
| Is it running? | `dc ps` |
| Follow the logs | `dc logs -f web jobs` |
| Restart the worker | `dc restart jobs` |
| Apply a changed setting | `dc up -d` |
| Make a user, or reset their password | `dc exec web bin/rails "users:password[EMAIL]"` |
| Make an admin (`/admin/sign_in`) | `dc exec web bin/rails "admin:create[EMAIL]"` |
| Give credits | `dc exec web bin/rails "credits:grant[EMAIL,500]"` |
| Rails console | `dc exec web bin/rails console` |
| Free disk space | `df -h /` |

Passwords are shown once. "Forgot password?" on the site doesn't work yet, because no email service is
set up.

## Status page

`https://status.<APP_HOST>` shows CPU, memory, disk and network for the server and each container, with
history. The Admin site's top bar has a **Server ↗** button that opens it. Its accounts are its own, separate from the app's. The first login is in `.env.beszel`:

```
ssh scenivora 'grep USER_ /srv/scenivora/.env.beszel'
```

Change that password after signing in, and add the partner as a user there. Logs aren't shown on the
page; use `dc logs`. On a new server, `KEY` is the public half of the hub's own SSH key
(`id_ed25519` in the `scenivora_beszel` volume), and the system is added with the host
`/beszel_socket/beszel.sock`.

## Backups

**Nothing is backed up automatically yet.** Until it is, run this on the Mac now and then. It copies the
main database and all files to `~/scenivora-backups`:

```
mkdir -p ~/scenivora-backups
ssh scenivora 'docker exec scenivora-db-1 pg_dump -U scenivora -Fc scenivora_production' > ~/scenivora-backups/db-$(date +%F).dump
ssh scenivora 'docker exec scenivora-web-1 tar -c -C /rails storage' > ~/scenivora-backups/storage-$(date +%F).tar
```

`RAILS_MASTER_KEY` must be kept too: the saved YouTube logins can't be read without it.

## Connecting a domain

The site is `scenivora.com`, bought at Cloudflare, whose DNS has two `A` records, `@` and `status`,
both pointing to the server and set to **DNS only** (grey cloud). With Cloudflare's proxy (orange
cloud) on, Caddy can fail to get its certificate, and the SSL mode would have to be "Full (strict)".

Before the domain, the site was at the server's IP with dashes followed by `.sslip.io`, a free service
that points such names at the IP. netcup's own hostname couldn't get an HTTPS certificate, because its
customers share one Let's Encrypt weekly limit.

To change the domain:

1. At the domain seller, add an `A` record pointing to the server's IP address.
2. On the server, change `APP_HOST` in `/srv/scenivora/.env.production`, then run `dc up -d`.
   Caddy gets the HTTPS certificate by itself. The status page needs a second `A` record, for `status`.
3. In Google Cloud, add `https://<domain>/youtube/callback` to the OAuth client's redirect addresses.

## Before opening to the public

- Check that a user with no credits can't start work that costs us money.
- Set up email, so password resets work.
- Automatic backups, and a bigger server.
- Then remove `SIGNUPS=closed` and run `dc up -d`.
