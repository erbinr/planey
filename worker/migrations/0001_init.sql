CREATE TABLE devices (id TEXT PRIMARY KEY, apns_token TEXT, start_token TEXT, sandbox INTEGER NOT NULL DEFAULT 0);
CREATE TABLE flights (
  id TEXT PRIMARY KEY, device_id TEXT NOT NULL, number TEXT NOT NULL, date TEXT NOT NULL,
  origin TEXT NOT NULL, destination TEXT NOT NULL, to_city TEXT NOT NULL, from_zone TEXT NOT NULL, to_zone TEXT NOT NULL,
  departure REAL NOT NULL, arrival REAL NOT NULL, state TEXT, next_poll REAL NOT NULL,
  activity_token TEXT, activity_started REAL, inbound_warned INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX flights_due ON flights (next_poll);
CREATE TABLE cache (path TEXT PRIMARY KEY, body TEXT NOT NULL, fetched REAL NOT NULL);
CREATE TABLE usage (month TEXT PRIMARY KEY, units INTEGER NOT NULL);
