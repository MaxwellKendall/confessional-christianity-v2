# Confessional Christianity infra (TKL-850)

AWS CDK app for the app's account data. Sign-in is the studio pool's (`StudioIdentity-{stage}` in
`~/dev/studio-platform`, `confessional` client, TKL-965): email code, Apple and Google. This app has no user
pool of its own. All changes go through CDK; nothing is created in the console. Account `397614038040`
(profile `aicoach-dev`, us-east-1), shared with ai-coach and remix as separate stacks.

```
bin/app.ts               entry; stage comes from `-c stage=…` (dev | prod), settings from cdk.json
lib/stack.ts             ConfessionalChristianity-{stage}: account sync, authorized by the studio pool
lib/sync.ts              the sync table, AppSync API, resolver and deletion hook (SYNC.md)
lib/mail.ts              ConfessionalChristianityMail-{stage}: the SES domain identity the studio pool's codes come from
scripts/outputs.ts       writes ../ios/App/Resources/{amplify_outputs,studio_auth}.{stage}.json
scripts/inbox-code.sh    dev only: prints the newest code mailed to the test inbox
test/                    vitest: CDK template assertions, sync resolvers
```

Sign-up codes are 6 digits; `EMAIL_OTP` sign-in codes are **8 digits** (Cognito's fixed length).

## Mail

The mail stack is separate because Cognito refuses an unverified SES identity, and DKIM verification
finishes minutes after the identity is created. Deploy it first and wait for
`aws sesv2 get-email-identity --email-identity <domain>` to show `SUCCESS`.

- **dev** sends from `no-reply@cc-dev-mail.barbrabell.com`. `barbrabell.com` is the only Route 53 zone
  in the account, so the stack writes the DKIM and MX records itself. Mail to any address at that
  subdomain lands in the stack's S3 bucket (`InboxBucket` output, 7-day expiry); the test address is
  `otp-test@cc-dev-mail.barbrabell.com`. SES has production access (checked 2026-12-03).
- **prod** sends from `no-reply@confessionalchristianity.com`. That domain's DNS is on Vercel (outside
  AWS), so the stack outputs `DkimRecords` to add there.

## Commands

```bash
npm test                                                  # unit tests, no AWS needed
npx cdk diff --all --profile aicoach-dev                  # read it before every deploy
npx cdk deploy --all --profile aicoach-dev                # dev (mail stack first)
AWS_PROFILE=aicoach-dev npm run outputs                   # ios/App/Resources/amplify_outputs.dev.json
npx cdk diff --all --profile aicoach-dev -c stage=prod    # prod: read it; stop on any table or SES identity replacement
npx cdk deploy --all --profile aicoach-dev -c stage=prod
AWS_PROFILE=aicoach-dev npm run outputs prod
```

Prod's sync table and SES identity are `RETAIN`. The old `ConfessionalChristianity-prod` pool (0 users) is orphaned, not
deleted, on the prod stack's next deploy.

## Account sync

See [Account sync](SYNC.md) for the AppSync transport, guardian access and account deletion contract.
