# @studio/auth (vendored copy)

Copied from `MaxwellKendall/studio-platform` (`packages/auth`, commit `be1f146`).

Because `studio-platform` is a private repository and Vercel builds
`confessional-christianity-v2` standalone, `@studio/auth` is installed via
`"file:./packages/studio-auth"`. Keep `src/index.ts` and `src/email.ts` identical to upstream
`packages/auth/src/`. `@studio/auth/email` (TKL-1239) is the canonical email rule the
account sign-in form uses; its test vectors are `test/fixtures/canonical-email.json`,
copied from studio-platform `testdata/canonical-email.json`.
