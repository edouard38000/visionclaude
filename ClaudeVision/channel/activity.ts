// The last 50 messages in and out, served on /activity.
export type ActivityEntry = {
  ts: string
  direction: 'in' | 'out'
  source: string
  text: string
  hasImage?: boolean
}

export const activityLog: ActivityEntry[] = []

export function logActivity(entry: ActivityEntry) {
  activityLog.unshift(entry)
  if (activityLog.length > 50) activityLog.length = 50
}
