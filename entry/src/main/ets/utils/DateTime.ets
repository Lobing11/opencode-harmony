function pad2(value: number): string {
  return value < 10 ? `0${value}` : `${value}`;
}

/**
 * Formats a session timestamp as `MM-DD HH:mm` in local time. Returns '' for
 * missing (<= 0) or NaN timestamps so the list can simply hide the label.
 */
export function formatSessionTime(timestampMs: number): string {
  if (timestampMs !== timestampMs || timestampMs <= 0) {
    return '';
  }
  const date: Date = new Date(timestampMs);
  return `${pad2(date.getMonth() + 1)}-${pad2(date.getDate())} ${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
}
