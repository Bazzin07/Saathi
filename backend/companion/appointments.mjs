import { validWindow } from '../appointment/window.mjs';
import { candidateRegistry } from './candidates.mjs';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';
import {
  AppointmentOrchestrator,
  localModel,
} from '../appointment/orchestrator.mjs';
import { browserBooking } from '../appointment/browser.mjs';
import { openLedger } from '../appointment/ledger.mjs';

// One paired handset, one pending review. This bridge has no public portal adapter.
// An operator can supply the same reviewed loopback adapter used by the preview.
export async function appointmentBridge(env = process.env) {
  if (!env.SAATHI_APPOINTMENT_ADAPTER || !env.SAATHI_APPOINTMENT_LEDGER)
    return null;
  const config = (
    await import(pathToFileURL(resolve(env.SAATHI_APPOINTMENT_ADAPTER)).href)
  ).default;
  if (typeof config.owner !== 'string' || !config.owner.trim())
    throw Error('An adapter owner is required.');
  const providers = new Map();
  let booking;
  let mappings;
  if (config.providers !== undefined) {
    if (
      !Array.isArray(config.providers) ||
      config.providers.length < 1 ||
      config.providers.length > 20
    )
      throw Error('Invalid provider list.');
    mappings = [];
    for (const provider of config.providers) {
      if (
        typeof provider.id !== 'string' ||
        !/^[a-z][a-z0-9-]{0,47}$/.test(provider.id) ||
        providers.has(provider.id) ||
        !Array.isArray(provider.candidates)
      ) {
        throw Error('Invalid or duplicate provider configuration.');
      }
      providers.set(provider.id, browserBooking(provider));
      mappings.push(
        ...provider.candidates.map((candidate) => ({
          ...candidate,
          provider: provider.id,
        })),
      );
    }
    // An upgraded older operator may explicitly retain the original route for
    // legacy rows without a provider id. New lists never guess a default.
    if (config.legacy) booking = browserBooking(config.legacy);
  } else {
    booking = browserBooking(config);
    mappings = (config.candidates ?? []).map((candidate) => ({
      ...candidate,
      provider: undefined,
    }));
  }
  const candidates = candidateRegistry(mappings);
  const controller = new AppointmentOrchestrator({
    model: localModel(),
    booking,
    providers,
    ledger: openLedger(env.SAATHI_APPOINTMENT_LEDGER),
  });
  return bridge(controller, config.owner, candidates);
}

export function bridge(
  controller,
  owner,
  candidates = candidateRegistry(),
) {
  let session, timer;
  const recoveryScope = controller.ledger?.recoveryScope?.(owner);
  const approving = new Set();
  function reset() {
    clearTimeout(timer);
    if (session) controller.end(session);
    session = undefined;
  }
  function invalidate() {
    if (!session) return;
    const state = controller.session(session);
    state.review = undefined;
    state.offers = undefined;
    state.version++;
  }
  async function run(
    {
      action,
      id,
      text,
      review,
      candidate,
      mode,
      operation,
      scope,
      when,
      offer,
    },
    signal,
  ) {
    const choice = action === 'select' ? candidates.select(candidate) : null;
    if (
      action === 'select' &&
      (!choice || !['book', 'availability'].includes(mode))
    ) {
      return { state: 'unsupported' };
    }
    if (action === 'recover') {
      if (scope !== undefined && scope !== recoveryScope)
        return { state: 'wrongScope' };
      if (
        typeof operation !== 'string' ||
        !/^[a-f0-9-]{36}$/.test(operation) ||
        signal.aborted
      )
        return { state: 'unavailable' };
      if (approving.has(operation))
        return { state: 'pending', operation, recoveryScope };
      if (session && controller.session(session).review?.id === operation) {
        invalidate();
      }
      const lookup = controller.open(owner);
      const abort = () => controller.end(lookup);
      signal.addEventListener('abort', abort, { once: true });
      try {
        return {
          ...(await controller.status(lookup, operation)),
          recoveryScope,
        };
      } finally {
        signal.removeEventListener('abort', abort);
        abort();
      }
    }
    if (action === 'begin' || action === 'select') {
      reset();
      session = controller.open(owner);
    } else if (!session || session !== id) return { state: 'stale' };
    const current = session;
    clearTimeout(timer);
    timer = setTimeout(reset, 120000);
    timer.unref();
    const abort = () => {
      if (current === session) reset();
    };
    if (signal.aborted) {
      abort();
      return { state: 'ended' };
    }
    signal.addEventListener('abort', abort, { once: true });
    try {
      let result;
      switch (action) {
        case 'select':
          result = await controller.select(
            current,
            choice,
            mode,
            validWindow(when) ? when : undefined,
          );
          break;
        case 'begin':
        case 'turn':
          result = await controller.turn(current, text);
          break;
        case 'prepareOffer':
          result = await controller.prepareOffer(current, offer);
          break;
        case 'prepare':
          result = await controller.prepareAvailable(current);
          break;
        case 'approve':
          if (scope !== undefined && scope !== recoveryScope)
            return { state: 'wrongScope' };
          if (approving.has(review))
            return { state: 'pending', operation: review, recoveryScope };
          approving.add(review);
          try {
            result = await controller.approve(current, review);
          } finally {
            approving.delete(review);
          }
          break;
        case 'status':
          result = await controller.status(current);
          break;
        default:
          return { state: 'unavailable' };
      }
      if (session !== current) return { state: 'ended' };
      return { ...result, session: current, recoveryScope };
    } finally {
      signal.removeEventListener('abort', abort);
    }
  }
  return { run, invalidate, reset, candidates };
}
