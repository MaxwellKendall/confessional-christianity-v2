// The AppSync sync endpoint the browser reads from (TKL-1190). A public
// endpoint, not a secret: AppSync authorizes every call by the Cognito ID token
// and derives ownership from its `sub` (infra/SYNC.md).
//   prod: `account_sync_url` in ios/App/Resources/amplify_outputs.prod.json
//   dev:  the ConfessionalChristianity-dev stack's AccountSyncUrl
export const publicSyncUrl = (
  env: Record<string, string | undefined> = process.env,
): string | null => {
  const url = env.NEXT_PUBLIC_ACCOUNT_SYNC_URL?.trim();
  if (!url || !url.startsWith('https://')) return null;
  return url;
};
