import { App } from "aws-cdk-lib";
import { Match, Template } from "aws-cdk-lib/assertions";
import { beforeAll, describe, expect, it } from "vitest";
import { AccountsStack, type Stage } from "../lib/stack.ts";
import { MailStack } from "../lib/mail.ts";
import config from "../cdk.json" with { type: "json" };

const env = { account: "111111111111", region: "us-east-1" };
const stages = config.context.stages as Record<
  Stage,
  { mailDomain: string; hostedZone?: string; testInbox?: boolean; studioUserPoolId: string; studioClientId: string }
>;

const synth = (stage: Stage) => {
  const app = new App();
  const mail = new MailStack(app, `ConfessionalChristianityMail-${stage}`, { env, stage, ...stages[stage] });
  const accounts = new AccountsStack(app, `ConfessionalChristianity-${stage}`, {
    env,
    stage,
    studioUserPoolId: stages[stage].studioUserPoolId,
    studioClientId: stages[stage].studioClientId,
  });
  return { mail: Template.fromStack(mail), accounts: Template.fromStack(accounts) };
};

let dev: ReturnType<typeof synth>;
let prod: ReturnType<typeof synth>;
beforeAll(() => {
  dev = synth("dev");
  prod = synth("prod");
});

describe("accounts stack (TKL-965: sign-in is the studio pool's)", () => {
  it("has no user pool, app client or identity provider of its own", () => {
    for (const t of [dev.accounts, prod.accounts]) {
      t.resourceCountIs("AWS::Cognito::UserPool", 0);
      t.resourceCountIs("AWS::Cognito::UserPoolClient", 0);
      t.resourceCountIs("AWS::Cognito::UserPoolIdentityProvider", 0);
    }
  });

  it("has no Apple sign-in or password-scrambling functions, and no public Function URL", () => {
    for (const t of [dev.accounts, prod.accounts]) {
      const handlers = Object.values(t.findResources("AWS::Lambda::Function"))
        .map((r) => (r as { Properties: { Handler: string } }).Properties.Handler);
      expect(handlers.every((h) => h === "index.handler")).toBe(true);
      expect(handlers).toHaveLength(2); // sync resolver + deletion hook
      t.resourceCountIs("AWS::Lambda::Url", 0);
      const statements = Object.values(t.findResources("AWS::IAM::Policy"))
        .flatMap((r) => (r as { Properties: { PolicyDocument: { Statement: Record<string, unknown>[] } } }).Properties.PolicyDocument.Statement);
      expect(JSON.stringify(statements)).not.toContain("cognito-idp");
    }
  });

  it("outputs no old pool, client or appleStart", () => {
    for (const t of [dev.accounts, prod.accounts]) {
      const outputs = Object.keys(t.findOutputs("*"));
      for (const gone of ["UserPoolId", "AppClientId", "AppleStartUrl"]) expect(outputs).not.toContain(gone);
    }
  });
});

describe("mail", () => {
  it("verifies each stage's sending domain with Easy DKIM, and keeps prod's", () => {
    dev.mail.hasResourceProperties("AWS::SES::EmailIdentity", { EmailIdentity: "cc-dev-mail.barbrabell.com" });
    prod.mail.hasResource("AWS::SES::EmailIdentity", {
      DeletionPolicy: "Retain",
      Properties: { EmailIdentity: "confessionalchristianity.com" },
    });
  });

  it("publishes dev's DKIM and inbox records in Route 53; prod's DNS is outside AWS", () => {
    dev.mail.resourcePropertiesCountIs("AWS::Route53::RecordSet", { Type: "CNAME" }, 3);
    dev.mail.hasResourceProperties("AWS::Route53::RecordSet", {
      Type: "MX",
      Name: "cc-dev-mail.barbrabell.com.",
      ResourceRecords: ["10 inbound-smtp.us-east-1.amazonaws.com"],
    });
    // SES's DKIM token names are already fully qualified: the zone must not be appended again.
    for (const r of Object.values(dev.mail.findResources("AWS::Route53::RecordSet", { Properties: { Type: "CNAME" } }))) {
      const name = JSON.stringify((r as { Properties: { Name: unknown } }).Properties.Name);
      expect(name).not.toContain("barbrabell.com");
      expect(name).toMatch(/\."\]\]\}$/);
    }
    prod.mail.resourceCountIs("AWS::Route53::RecordSet", 0);
    prod.mail.hasOutput("DkimRecords", {});
  });

  it("gives dev an inbox agents can read (S3) and prod none", () => {
    dev.mail.hasResourceProperties("AWS::SES::ReceiptRule", {
      Rule: Match.objectLike({
        Recipients: ["cc-dev-mail.barbrabell.com"],
        Actions: [Match.objectLike({ S3Action: Match.objectLike({ ObjectKeyPrefix: "inbox/" }) })],
      }),
    });
    prod.mail.resourceCountIs("AWS::SES::ReceiptRule", 0);
    prod.mail.resourceCountIs("AWS::S3::Bucket", 0);
  });
});

describe("account sync", () => {
  it("authorizes only the studio pool and confessional client, on both stages", () => {
    dev.accounts.hasResourceProperties("AWS::AppSync::GraphQLApi", {
      AuthenticationType: "AMAZON_COGNITO_USER_POOLS",
      UserPoolConfig: {
        UserPoolId: "us-east-1_7As1IQnUY",
        AppIdClientRegex: "^7j0hcan1l99f805snqr73eci21$",
        DefaultAction: "ALLOW",
      },
      AdditionalAuthenticationProviders: Match.absent(),
    });

    prod.accounts.hasResourceProperties("AWS::AppSync::GraphQLApi", {
      AuthenticationType: "AMAZON_COGNITO_USER_POOLS",
      UserPoolConfig: {
        UserPoolId: "us-east-1_80qmmpRpD",
        AppIdClientRegex: "^138ua04t4vtitttt5uaq72iji2$",
        DefaultAction: "ALLOW",
      },
      AdditionalAuthenticationProviders: Match.absent(),
    });

    for (const [stage, { accounts }] of [["dev", dev], ["prod", prod]] as const) {
      const tableLogicalId = Object.keys(accounts.findResources("AWS::DynamoDB::Table"))[0];
      accounts.hasResourceProperties("AWS::DynamoDB::Table", {
        KeySchema: [{ AttributeName: "pk", KeyType: "HASH" }, { AttributeName: "sk", KeyType: "RANGE" }],
      });
      accounts.hasResourceProperties("AWS::AppSync::Resolver", { TypeName: "Mutation", FieldName: "pushSync" });
      accounts.hasResourceProperties("AWS::AppSync::Resolver", { TypeName: "Query", FieldName: "pullSync" });
      accounts.hasOutput("AccountSyncUrl", {});
      accounts.hasResourceProperties("AWS::Lambda::Function", {
        FunctionName: `ConfessionalChristianity-sync-delete-${stage}`,
        Runtime: "nodejs22.x",
        Handler: "index.handler",
        Environment: { Variables: { SYNC_TABLE: { Ref: tableLogicalId } } },
      });
      accounts.hasOutput("AccountSyncDeleteFunctionName", {});
      // TKL-1091: the deletion hook deletes in batches.
      accounts.hasResourceProperties("AWS::IAM::Policy", {
        PolicyDocument: {
          Statement: Match.arrayWith([
            Match.objectLike({ Action: Match.arrayWith(["dynamodb:DeleteItem", "dynamodb:BatchWriteItem"]) }),
          ]),
        },
      });
      const schemas = Object.values(accounts.findResources("AWS::AppSync::GraphQLSchema"));
      expect(schemas).toHaveLength(1);
      const definition = (schemas[0] as { Properties: { Definition: string } }).Properties.Definition;
      expect(definition).toContain("pushSync(changes: [SyncChangeInput!]!): [SyncPushResult!]! @aws_cognito_user_pools");
      expect(definition).toContain("pullSync(table: String!, after: String = \"0\", limit: Int = 50): [SyncRecord!]! @aws_cognito_user_pools");
      expect(definition).toContain("note_id: ID");
      expect(definition).toContain("enum SyncPushStatus");
      expect(definition).toContain("enum SyncPushReason");
    }
    prod.accounts.hasResource("AWS::DynamoDB::Table", { DeletionPolicy: "Retain" });
  });
});
