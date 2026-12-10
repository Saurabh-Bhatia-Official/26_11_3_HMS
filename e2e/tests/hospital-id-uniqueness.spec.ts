import { expect, test } from '@playwright/test';
import {
  beginHospitalRegistration,
  expectHospitalPersisted,
  fillHospitalDetails,
  finishHospitalRegistration,
  newHospitalAccount,
  signOutAndTryLogin,
} from './helpers';

test('assigns different 12-digit IDs to concurrently registered hospitals', async ({
  browser,
  request,
}) => {
  const firstAccount = newHospitalAccount();
  const secondAccount = newHospitalAccount();
  const firstContext = await browser.newContext();
  const secondContext = await browser.newContext();
  const firstPage = await firstContext.newPage();
  const secondPage = await secondContext.newPage();

  try {
    await Promise.all([
      beginHospitalRegistration(firstPage),
      beginHospitalRegistration(secondPage),
    ]);
    await Promise.all([
      fillHospitalDetails(firstPage, firstAccount),
      fillHospitalDetails(secondPage, secondAccount),
    ]);
    await Promise.all([
      finishHospitalRegistration(firstPage, firstAccount),
      finishHospitalRegistration(secondPage, secondAccount),
    ]);

    expect(firstAccount.hospitalId).toMatch(/^[0-9]{12}$/);
    expect(secondAccount.hospitalId).toMatch(/^[0-9]{12}$/);
    expect(firstAccount.hospitalId).not.toBe(secondAccount.hospitalId);

    await signOutAndTryLogin(firstPage, firstAccount);
    await Promise.all([
      expectHospitalPersisted(request, firstAccount),
      expectHospitalPersisted(request, secondAccount),
    ]);
  } finally {
    await firstContext.close();
    await secondContext.close();
  }
});
