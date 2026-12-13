-- label: key_20pct_v1
-- native: keyeq sw_twentypercent 1
SELECT * FROM sw_twentypercent WHERE twentypercent1 = 1;
-- label: noindex_20pct_v1
-- native: scan sw_twentypercent * twentypercent2 = 1
SELECT * FROM sw_twentypercent WHERE twentypercent2 = 1;
-- label: key_20pct_v2
-- native: keyeq sw_twentypercent 2
SELECT * FROM sw_twentypercent WHERE twentypercent1 = 2;
-- label: noindex_20pct_v2
-- native: scan sw_twentypercent * twentypercent2 = 2
SELECT * FROM sw_twentypercent WHERE twentypercent2 = 2;
-- label: key_20pct_v3
-- native: keyeq sw_twentypercent 3
SELECT * FROM sw_twentypercent WHERE twentypercent1 = 3;
-- label: noindex_20pct_v3
-- native: scan sw_twentypercent * twentypercent2 = 3
SELECT * FROM sw_twentypercent WHERE twentypercent2 = 3;
-- label: key_20pct_v4
-- native: keyeq sw_twentypercent 4
SELECT * FROM sw_twentypercent WHERE twentypercent1 = 4;
-- label: noindex_20pct_v4
-- native: scan sw_twentypercent * twentypercent2 = 4
SELECT * FROM sw_twentypercent WHERE twentypercent2 = 4;
-- label: key_20pct_v5
-- native: keyeq sw_twentypercent 5
SELECT * FROM sw_twentypercent WHERE twentypercent1 = 5;
-- label: noindex_20pct_v5
-- native: scan sw_twentypercent * twentypercent2 = 5
SELECT * FROM sw_twentypercent WHERE twentypercent2 = 5;
