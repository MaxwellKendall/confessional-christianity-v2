// Writes ios/App/Resources/amplify_outputs.{stage}.json (Amplify Swift's config format) and
// studio_auth.{stage}.json (StudioKit's appleStart and deletion endpoints), and prints the server's settings.
// The IDs aren't secrets, so the files are committed. TKL-965: both stages sign in through the studio pool
// (StudioIdentity-<stage>, confessional client); ConfessionalChristianity-<stage> adds only the sync URL.
import { mkdirSync, writeFileSync } from "node:fs";
import { stackOutputs } from "./stack.ts";
import { appOutputs } from "./outputs-lib.ts";

const stage = process.argv[2] ?? "dev";
if (stage !== "dev" && stage !== "prod") throw new Error(`Unknown stage "${stage}": use dev or prod`);
const { amplify, studioAuth } = appOutputs(
  await stackOutputs(`StudioIdentity-${stage}`),
  await stackOutputs(`ConfessionalChristianity-${stage}`),
);

const dir = new URL("../../ios/App/Resources/", import.meta.url);
mkdirSync(dir, { recursive: true });
for (const [name, body] of [[`amplify_outputs.${stage}.json`, amplify], [`studio_auth.${stage}.json`, studioAuth]] as const) {
  const path = new URL(name, dir);
  writeFileSync(path, JSON.stringify(body, null, 2) + "\n");
  console.log(`Wrote ${path.pathname}`);
}
console.log(`Server settings: STUDIO_USER_POOL_ID=${amplify.auth.user_pool_id} STUDIO_CLIENT_ID=${amplify.auth.user_pool_client_id}`);
