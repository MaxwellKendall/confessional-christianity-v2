// TKL-965: the app's client config, from StudioIdentity-<stage> (auth, hosted Apple/Google, StudioKit endpoints)
// and ConfessionalChristianity-<stage> (only the account sync URL). Pure, so it is unit-tested.
type Outputs = Record<string, string | undefined>;

const CALLBACK = "confessional://auth";

export function appOutputs(studio: Outputs, app: Outputs) {
  const { Region: region, UserPoolId: userPoolId, ClientIdConfessional: clientId } = studio;
  if (!region || !userPoolId || !clientId) throw new Error("StudioIdentity stack is missing Region, UserPoolId or ClientIdConfessional");
  if (!app.AccountSyncUrl) throw new Error("ConfessionalChristianity stack is missing AccountSyncUrl");
  const amplify = {
    version: "1.4",
    auth: {
      aws_region: region,
      user_pool_id: userPoolId,
      user_pool_client_id: clientId,
      // Hosted Google (and Apple on the web page) return to the app's `confessional` URL scheme.
      ...(studio.HostedDomain
        ? {
            oauth: {
              identity_providers: ["SIGN_IN_WITH_APPLE", "GOOGLE"],
              domain: studio.HostedDomain,
              scopes: ["openid", "email", "profile", "aws.cognito.signin.user.admin"],
              redirect_sign_in_uri: [CALLBACK],
              redirect_sign_out_uri: [CALLBACK],
              response_type: "code",
            },
          }
        : {}),
      standard_required_attributes: ["email"],
      username_attributes: ["email"],
      user_verification_types: ["email"],
      unauthenticated_identities_enabled: false,
      mfa_configuration: "NONE",
      mfa_methods: [] as string[],
    },
    // TKL-1071: Amplify's schema keeps app data in "custom".
    custom: { account_sync_url: app.AccountSyncUrl },
  };
  // StudioKit's StudioEndpoints (studio-platform `npm run outputs` writes the same shape).
  const studioAuth = {
    product: "confessional",
    appleStartUrl: studio.AppleStartUrl ?? null,
    deleteAccountUrl: studio.DeleteAccountUrl ?? null,
  };
  return { amplify, studioAuth };
}
