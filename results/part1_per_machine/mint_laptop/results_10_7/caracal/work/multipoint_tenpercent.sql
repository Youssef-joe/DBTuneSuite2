-- label: key_10pct_v1
-- native: keyeq sw_tenpercent 1
SELECT * FROM sw_tenpercent WHERE tenpercent1 = 1;
-- label: noindex_10pct_v1
-- native: scan sw_tenpercent * tenpercent2 = 1
SELECT * FROM sw_tenpercent WHERE tenpercent2 = 1;
-- label: key_10pct_v2
-- native: keyeq sw_tenpercent 2
SELECT * FROM sw_tenpercent WHERE tenpercent1 = 2;
-- label: noindex_10pct_v2
-- native: scan sw_tenpercent * tenpercent2 = 2
SELECT * FROM sw_tenpercent WHERE tenpercent2 = 2;
-- label: key_10pct_v3
-- native: keyeq sw_tenpercent 3
SELECT * FROM sw_tenpercent WHERE tenpercent1 = 3;
-- label: noindex_10pct_v3
-- native: scan sw_tenpercent * tenpercent2 = 3
SELECT * FROM sw_tenpercent WHERE tenpercent2 = 3;
-- label: key_10pct_v4
-- native: keyeq sw_tenpercent 4
SELECT * FROM sw_tenpercent WHERE tenpercent1 = 4;
-- label: noindex_10pct_v4
-- native: scan sw_tenpercent * tenpercent2 = 4
SELECT * FROM sw_tenpercent WHERE tenpercent2 = 4;
-- label: key_10pct_v5
-- native: keyeq sw_tenpercent 5
SELECT * FROM sw_tenpercent WHERE tenpercent1 = 5;
-- label: noindex_10pct_v5
-- native: scan sw_tenpercent * tenpercent2 = 5
SELECT * FROM sw_tenpercent WHERE tenpercent2 = 5;
