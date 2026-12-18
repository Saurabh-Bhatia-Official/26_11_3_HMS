import {
  expect,
  type APIRequestContext,
  type Locator,
  type Page,
} from '@playwright/test';

export const adminPassword = 'CareSyncE2E!2026';

export interface HospitalAccount {
  hospitalId: string;
  hospitalName: string;
  adminFullName: string;
  adminUsername: string;
}

export function newHospitalAccount(): HospitalAccount {
  const suffix = `${Date.now()}_${Math.random().toString(36).slice(2, 8)}`;
  return {
    hospitalId: '',
    hospitalName: `E2E Hospital ${suffix}`,
    adminFullName: `E2E Admin ${suffix}`,
    adminUsername: `e2e_admin_${suffix}`,
  };
}

function logBrowserErrors(page: Page) {
  page.on('pageerror', (error) =>
    console.error(`[browser page error] ${error.message}`),
  );
  page.on('console', (message) => {
    if (message.type() === 'error') {
      console.error(`[browser console error] ${message.text()}`);
    }
  });
}

async function typeIntoField(field: Locator, value: string) {
  await field.click();
  await field.press('Control+A');
  await field.pressSequentially(value);
  await expect(field).toHaveValue(value);
}

export async function beginHospitalRegistration(page: Page) {
  logBrowserErrors(page);
  await page.goto('/');
  const createAccount = page.getByRole('button', { name: /Create\s+Account/ });
  await expect(createAccount).toBeVisible();
  await createAccount.click();
  await expect(page.getByLabel('Hospital / Facility Name *')).toBeVisible();
}

export async function fillHospitalDetails(
  page: Page,
  account: HospitalAccount,
) {
  await typeIntoField(
    page.getByRole('textbox', { name: 'Hospital / Facility Name *' }),
    account.hospitalName,
  );
  const branchCode = `E2E-${account.adminUsername}`.toUpperCase();
  const branchCodeField = page.getByRole('textbox', {
    name: /^Branch Code/,
  });
  await typeIntoField(branchCodeField, branchCode);
}

export async function finishHospitalRegistration(
  page: Page,
  account: HospitalAccount,
  options: { mismatchedPasswordFirst?: boolean } = {},
) {
  const registrationResponse = page.waitForResponse(
    (response) =>
      response.url().endsWith('/api/v1/hospital-registrations/hospital') &&
      response.request().method() === 'POST',
    { timeout: 15_000 },
  );
  await page
    .getByRole('button', { name: 'Register Hospital & Generate ID' })
    .click();
  const response = await registrationResponse;
  expect(response.status()).toBe(201);
  const registration: unknown = await response.json();
  if (
    typeof registration !== 'object' ||
    registration === null ||
    !('hospitalId' in registration) ||
    typeof registration.hospitalId !== 'string'
  ) {
    throw new Error('Hospital registration response did not contain its ID.');
  }
  account.hospitalId = registration.hospitalId;
  expect(account.hospitalId).toMatch(/^[0-9]{12}$/);

  const createAdminButton = page.getByRole('button', {
    name: 'Create Super Admin Account',
    exact: true,
  });
  await expect(createAdminButton).toBeVisible();
  await createAdminButton.click();
  await typeIntoField(
    page.getByLabel('Super Admin Full Name *'),
    account.adminFullName,
  );
  await typeIntoField(
    page.getByLabel('Super Admin Username *'),
    account.adminUsername,
  );
  await typeIntoField(
    page.getByLabel('Password *', { exact: true }),
    adminPassword,
  );
  await typeIntoField(
    page.getByLabel('Confirm Password *'),
    options.mismatchedPasswordFirst ? `${adminPassword}wrong` : adminPassword,
  );

  const createAdmin = page.getByRole('button', {
    name: 'Create Super Admin Account',
    exact: true,
  });
  await createAdmin.click();

  if (options.mismatchedPasswordFirst) {
    await expect(page.getByText('Passwords do not match')).toBeVisible();
    await typeIntoField(page.getByLabel('Confirm Password *'), adminPassword);
    await createAdmin.click();
  }

  await expect(
    page.getByRole('heading', { name: 'Hospitals & Multi-Branch Network' }),
  ).toBeVisible();
  await expect(
    page.locator('flt-semantics').filter({ hasText: account.hospitalName }).first(),
  ).toBeAttached();
}

export async function signOutAndTryLogin(
  page: Page,
  account: HospitalAccount,
) {
  await page.getByRole('button', { name: /User menu/ }).click();
  await page.getByRole('menuitem', { name: 'Sign Out' }).click();
  const enterCode = page.getByRole('button', { name: /Enter 12-Digit\s+Code/ });
  await expect(enterCode).toBeVisible();
  await enterCode.click();
  await page.getByRole('button', { name: /Super Admin\s+Login/ }).click();

  await typeIntoField(
    page.getByLabel('12-Digit Hospital ID (optional)'),
    account.hospitalId,
  );
  await typeIntoField(
    page.getByLabel('Username or email'),
    account.adminUsername,
  );
  await typeIntoField(page.getByLabel('Password'), `${adminPassword}wrong`);
  await page.getByRole('button', { name: 'Login', exact: true }).click();
  await expect(
    page.getByRole('button', { name: 'Login', exact: true }),
  ).toBeVisible();

  await typeIntoField(page.getByLabel('Password'), adminPassword);
  await page.getByRole('button', { name: 'Login', exact: true }).click();
  await expect(
    page.getByRole('heading', { name: 'Hospitals & Multi-Branch Network' }),
  ).toBeVisible();
  await expect(
    page.locator('flt-semantics').filter({ hasText: account.hospitalName }).first(),
  ).toBeAttached();
}

export async function expectHospitalPersisted(
  request: APIRequestContext,
  account: HospitalAccount,
) {
  const apiBase = `http://127.0.0.1:${process.env.E2E_API_PORT ?? '13223'}`;
  const response = await request.get(
    `${apiBase}/api/v1/hospitals/lookup/${account.hospitalId}`,
  );
  expect(response.status()).toBe(200);
  const persistedHospital: unknown = await response.json();
  expect(persistedHospital).toEqual(
    expect.objectContaining({
      hospitalId: account.hospitalId,
      name: account.hospitalName,
    }),
  );
}
