import { expect, test } from '@playwright/test';
import {
  beginHospitalRegistration,
  expectHospitalPersisted,
  fillHospitalDetails,
  finishHospitalRegistration,
  newHospitalAccount,
  signOutAndTryLogin,
} from './helpers';

test('registers a hospital, signs its admin in, and reads the saved hospital back', async ({
  page,
  request,
}) => {
  const account = newHospitalAccount();

  await beginHospitalRegistration(page);
  await fillHospitalDetails(page, account);
  await finishHospitalRegistration(page, account);

  expect(account.hospitalId).toMatch(/^[0-9]{12}$/);
  await signOutAndTryLogin(page, account);
  await expectHospitalPersisted(request, account);
});
