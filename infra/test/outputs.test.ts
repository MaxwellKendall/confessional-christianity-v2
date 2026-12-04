// TKL-965: both stages sign in through the studio pool; the app's own stack adds only the sync URL.
import { describe, expect, it } from "vitest";
import { appOutputs } from "../scripts/outputs-lib.ts";

const studio = {
  Region: "us-east-1",
  UserPoolId: "us-east-1_7As1IQnUY",
  ClientIdConfessional: "7j0hcan1l99f805snqr73eci21",
  ClientIdRemix: "other",
  HostedDomain: "tkl-studio-dev.auth.us-east-1.amazoncognito.com",
  AppleStartUrl: "https://apple.example/",
  DeleteAccountUrl: "https://delete.example/",
};
const app = { AccountSyncUrl: "https://sync.example/graphql", UserPoolId: "us-east-1_Tbhzx2V7a", AppleStartUrl: "https://old-apple.example/" };

describe("appOutputs", () => {
  const { amplify, studioAuth } = appOutputs(studio, app);

  it("uses the studio pool's confessional client, never the app's own pool", () => {
    expect(amplify.auth.user_pool_id).toBe("us-east-1_7As1IQnUY");
    expect(amplify.auth.user_pool_client_id).toBe("7j0hcan1l99f805snqr73eci21");
    expect(JSON.stringify(amplify)).not.toContain("Tbhzx2V7a");
    expect(JSON.stringify(amplify)).not.toContain("old-apple");
  });

  it("has the hosted sign-in block for Apple and Google returning to confessional://auth", () => {
    expect(amplify.auth.oauth).toEqual({
      identity_providers: ["SIGN_IN_WITH_APPLE", "GOOGLE"],
      domain: "tkl-studio-dev.auth.us-east-1.amazoncognito.com",
      scopes: ["openid", "email", "profile", "aws.cognito.signin.user.admin"],
      redirect_sign_in_uri: ["confessional://auth"],
      redirect_sign_out_uri: ["confessional://auth"],
      response_type: "code",
    });
  });

  it("keeps the sync URL in custom", () => {
    expect(amplify.custom).toEqual({ account_sync_url: "https://sync.example/graphql" });
  });

  it("writes StudioKit's studio_auth file (appleStart and deletion endpoints)", () => {
    expect(studioAuth).toEqual({ product: "confessional", appleStartUrl: "https://apple.example/", deleteAccountUrl: "https://delete.example/" });
  });

  it("refuses a studio stack without the confessional client or the sync URL", () => {
    expect(() => appOutputs({ ...studio, ClientIdConfessional: undefined as unknown as string }, app)).toThrow(/ClientIdConfessional/);
    expect(() => appOutputs(studio, {})).toThrow(/AccountSyncUrl/);
  });
});
