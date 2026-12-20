// Preserve explicit scheduling words. The provider interprets the date in its
// own calendar. An ambiguous choice stays a clarification in Saathi.
const day = String.raw`(?:today|tomorrow|(?:(?:next|this)\s+)?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)|aaj|kal|somvaar|mangalvaar|budhvaar|guruvaar|shukravaar|shanivaar|ravivaar|आज|कल|सोमवार|मंगलवार|बुधवार|गुरुवार|शुक्रवार|शनिवार|रविवार|\d{4}-\d{2}-\d{2})`;
const period = String.raw`(?:morning|afternoon|evening|subah|dopahar|shaam|सुबह|दोपहर|शाम|(?:[01]?\d|2[0-3]):[0-5]\d(?:\s*(?:am|pm))?|(?:0?[1-9]|1[0-2])\s*(?:am|pm)|[०-९\d]{1,2}\s*बजे)`;
const point = String.raw`${day}(?:\s+(?:at\s+)?${period})?`;
const exact = new RegExp(
  String.raw`^${point}(?:\s+(?:to|through|until|से)\s+${point})?$`,
  'iu',
);
const spans = new RegExp(
  String.raw`(?<![\p{L}\p{M}\d])${point}(?:\s+(?:to|through|until|से)\s+${point})?(?![\p{L}\p{M}\d])`,
  'giu',
);
const ambiguity =
  /(?<![\p{L}\p{M}])(?:not|or|या|नहीं|nahin|nahi|maybe)(?![\p{L}\p{M}])/iu;

export function validWindow(value) {
  if (
    typeof value !== 'string' ||
    value.length > 75 ||
    value !== value.trim() ||
    !exact.test(value)
  )
    return false;
  return [...value.matchAll(/\b\d{4}-\d{2}-\d{2}\b/g)].every(([date]) => {
    const parsed = new Date(date + 'T00:00:00Z');
    return (
      Number.isFinite(parsed.getTime()) &&
      parsed.toISOString().slice(0, 10) === date
    );
  });
}

export function literalWindow(text) {
  if (typeof text !== 'string' || ambiguity.test(text)) return '';
  const matches = [...text.matchAll(spans)];
  if (matches.length !== 1) return '';
  const [{ 0: value, index }] = matches;
  const rest = text.slice(index + value.length);
  // Don't retain a partial day when the user supplied a timing constraint
  // the grammar did not represent.
  if (
    /^\s+(?:at|around|after|before|between|from|for|to|until|through|से|तक|के बाद|के पहले)\b/iu.test(
      rest,
    ) ||
    /\b\d+\s+(?:nights?|days?)\b/iu.test(rest)
  )
    return '';
  return validWindow(value) ? value : '';
}
