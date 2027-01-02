-- Email OTP login: the latest OTP of each email, one row per email.
-- Additive only: no existing table is altered.
--
-- A new OTP replaces the row, so only the latest one works. The row stays after
-- a login (expired), because it also counts the OTPs sent in the current hour.
-- There is no link to users: an OTP is sent before a new user exists.

CREATE TABLE login_otps (
    email            TEXT PRIMARY KEY,
    otp_hash         TEXT NOT NULL,
    attempts         INT NOT NULL DEFAULT 0,
    sent_at          TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at       TIMESTAMPTZ NOT NULL,
    hour_started_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    sent_in_hour     INT NOT NULL DEFAULT 1
);
