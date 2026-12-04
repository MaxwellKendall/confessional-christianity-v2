// TKL-1041, TKL-965: Release bundles the studio prod pool config (amplify_outputs.prod.json),
// Debug the studio dev pool (amplify_outputs.dev.json), each with its StudioKit endpoints
// (studio_auth.<stage>.json), and the committed Xcode project excludes the other stage's pair.
import { readFileSync } from 'fs';
import { join } from 'path';
import { describe, expect, test } from 'vitest';

const root = join(__dirname, '..');
const resourcesDir = join(root, 'ios/App/Resources');
const projectYml = readFileSync(join(root, 'ios/App/project.yml'), 'utf8');
const pbxproj = readFileSync(join(root, 'ios/App/ConfessionalChristianity.xcodeproj/project.pbxproj'), 'utf8');
const authService = readFileSync(join(root, 'ios/App/Sources/Auth/AuthService.swift'), 'utf8');

describe('iOS Amplify auth configuration', () => {
  test('prod config points at Studio-prod confessional client and prod AccountSyncUrl', () => {
    const prod = JSON.parse(readFileSync(join(resourcesDir, 'amplify_outputs.prod.json'), 'utf8'));
    expect(prod.version).toBe('1.4');
    expect(prod.auth).toMatchObject({
      aws_region: 'us-east-1',
      user_pool_id: 'us-east-1_80qmmpRpD',
      user_pool_client_id: '138ua04t4vtitttt5uaq72iji2',
      username_attributes: ['email'],
      user_verification_types: ['email'],
    });
    expect(prod.custom?.account_sync_url).toMatch(
      /^https:\/\/[a-z0-9]+\.appsync-api\.us-east-1\.amazonaws\.com\/graphql$/,
    );
  });

  test('dev config is the studio dev pool (Studio-dev confessional client), distinct from prod', () => {
    const dev = JSON.parse(readFileSync(join(resourcesDir, 'amplify_outputs.dev.json'), 'utf8'));
    const prod = JSON.parse(readFileSync(join(resourcesDir, 'amplify_outputs.prod.json'), 'utf8'));
    expect(dev.auth).toMatchObject({
      aws_region: 'us-east-1',
      user_pool_id: 'us-east-1_7As1IQnUY',
      user_pool_client_id: '7j0hcan1l99f805snqr73eci21',
    });
    expect(dev.auth.user_pool_id).not.toBe(prod.auth.user_pool_id);
    expect(dev.auth.user_pool_client_id).not.toBe(prod.auth.user_pool_client_id);
    expect(dev.custom?.account_sync_url).toMatch(
      /^https:\/\/[a-z0-9]+\.appsync-api\.us-east-1\.amazonaws\.com\/graphql$/,
    );
    expect(dev.custom?.account_sync_url).not.toBe(prod.custom?.account_sync_url);
  });

  test('both stages carry hosted Apple/Google back to confessional://auth and StudioKit endpoints', () => {
    for (const stage of ['dev', 'prod']) {
      const amplify = JSON.parse(readFileSync(join(resourcesDir, `amplify_outputs.${stage}.json`), 'utf8'));
      expect(amplify.auth.oauth).toMatchObject({
        identity_providers: ['SIGN_IN_WITH_APPLE', 'GOOGLE'],
        domain: `tkl-studio-${stage}.auth.us-east-1.amazoncognito.com`,
        redirect_sign_in_uri: ['confessional://auth'],
      });
      const endpoints = JSON.parse(readFileSync(join(resourcesDir, `studio_auth.${stage}.json`), 'utf8'));
      expect(endpoints.product).toBe('confessional');
      expect(endpoints.appleStartUrl).toMatch(/^https:\/\/[a-z0-9]+\.lambda-url\.us-east-1\.on\.aws\/$/);
      expect(endpoints.deleteAccountUrl).toMatch(/^https:\/\/[a-z0-9]+\.lambda-url\.us-east-1\.on\.aws\/$/);
    }
  });

  test('registers the confessional URL scheme and Sign in with Apple', () => {
    const plist = readFileSync(join(root, 'ios/App/Sources/Info.plist'), 'utf8');
    expect(plist).toMatch(/<string>confessional<\/string>/);
    const entitlements = readFileSync(join(root, 'ios/App/Sources/ConfessionalChristianity.entitlements'), 'utf8');
    expect(entitlements).toContain('com.apple.developer.applesignin');
  });

  test('generated Xcode project bundles prod in Release and dev in Debug', () => {
    for (const file of ['amplify_outputs.prod.json', 'amplify_outputs.dev.json', 'studio_auth.prod.json', 'studio_auth.dev.json']) {
      expect(pbxproj).toContain(`${file} in Resources`);
    }
    expect(pbxproj).toMatch(/EXCLUDED_SOURCE_FILE_NAMES = \(?\s*"?amplify_outputs\.prod\.json"?,?\s*"?studio_auth\.prod\.json"?/);
    expect(pbxproj).toMatch(/EXCLUDED_SOURCE_FILE_NAMES = \(?\s*"?amplify_outputs\.dev\.json"?,?\s*"?studio_auth\.dev\.json"?/);
  });

  test('project.yml and AuthService have no stale prod-missing comments', () => {
    expect(projectYml).not.toMatch(/TKL-893|TKL-1037/);
    expect(authService).not.toMatch(/TKL-893|TKL-1037/);
  });
});
