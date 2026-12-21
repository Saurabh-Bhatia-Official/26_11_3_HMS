import { expect, test } from '@playwright/test';
import {
  beginHospitalRegistration,
  expectHospitalPersisted,
  fillHospitalDetails,
  finishHospitalRegistration,
  newHospitalAccount,
  signOutAndTryLogin,
} from './helpers';

test('rejects invalid onboarding input before completing and persisting registration', async ({
  page,
  request,
}) => {
  const account = newHospitalAccount();

  await beginHospitalRegistration(page);
  await page
    .getByRole('button', { name: 'Register Hospital & Generate ID' })
    .click();
  await expect(page.getByText('Hospital name is required')).toBeVisible();
  await expect(page.getByText('Code is required')).toBeVisible();

  await fillHospitalDetails(page, account);
  await finishHospitalRegistration(page, account, {
    mismatchedPasswordFirst: true,
  });

  await signOutAndTryLogin(page, account);
  await expectHospitalPersisted(request, account);
});
