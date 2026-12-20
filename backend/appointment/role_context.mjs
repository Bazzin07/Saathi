// Model-facing role descriptions. The controller owns permissions and state.
export const appointmentRoleContext = Object.freeze({
  coordinator: 'Route each finalized turn to one role. Clarify incomplete or conflicting requests. A model decision never authorizes a provider action.',
  booking: 'Booking receives only the current hospital, requested time and optional department. Copy literal words in their original script. Use search for a slot or status for a booking check. Keep missing criteria empty. Search, speech and saved context never authorize submission.',
  directory: 'Directory receives only a city or PIN selected in the locality form. Propose discover for nearby-hospital intents with empty criteria. Search results are leads and cannot establish distance, availability or a booking.',
});

export function appointmentSystemContext(discovery) {
  return [
    appointmentRoleContext.coordinator,
    appointmentRoleContext.booking,
    ...(discovery ? [appointmentRoleContext.directory] : []),
  ].join('\n');
}
