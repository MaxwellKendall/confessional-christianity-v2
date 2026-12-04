import { CfnOutput, Stack, type StackProps } from "aws-cdk-lib";
import * as cognito from "aws-cdk-lib/aws-cognito";
import type { Construct } from "constructs";
import { addAccountSync } from "./sync.ts";

export type Stage = "dev" | "prod";

export interface AccountsStackProps extends StackProps {
  stage: Stage;
  /** Studio Cognito user pool ID (Studio-dev / Studio-prod) that authorizes account sync tokens. */
  studioUserPoolId: string;
  /** Studio confessional app client ID accepted by the sync AppSync API (appIdClientRegex). */
  studioClientId: string;
}

/**
 * The app's account data. Sign-in is the studio pool's (StudioIdentity-<stage> in studio-platform, `confessional`
 * client, TKL-965): this stack has no user pool of its own, only account sync (TKL-891, TKL-1071) authorized by
 * the studio pool, plus the deletion hook the studio's DeleteAccount Lambda invokes.
 */
export class AccountsStack extends Stack {
  constructor(scope: Construct, id: string, props: AccountsStackProps) {
    super(scope, id, props);
    const { stage, studioUserPoolId, studioClientId } = props;

    const studioPool = cognito.UserPool.fromUserPoolId(this, "StudioUsers", studioUserPoolId);
    addAccountSync(this, { studioPool, studioClientId }, stage);

    new CfnOutput(this, "Region", { value: this.region });
  }
}
