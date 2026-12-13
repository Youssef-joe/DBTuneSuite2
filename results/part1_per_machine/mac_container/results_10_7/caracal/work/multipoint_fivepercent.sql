-- label: key_5pct_v1
-- native: keyeq sw_fivepercent 1
SELECT * FROM sw_fivepercent WHERE fivepercent1 = 1;
-- label: noindex_5pct_v1
-- native: scan sw_fivepercent * fivepercent2 = 1
SELECT * FROM sw_fivepercent WHERE fivepercent2 = 1;
-- label: key_5pct_v2
-- native: keyeq sw_fivepercent 2
SELECT * FROM sw_fivepercent WHERE fivepercent1 = 2;
-- label: noindex_5pct_v2
-- native: scan sw_fivepercent * fivepercent2 = 2
SELECT * FROM sw_fivepercent WHERE fivepercent2 = 2;
-- label: key_5pct_v3
-- native: keyeq sw_fivepercent 3
SELECT * FROM sw_fivepercent WHERE fivepercent1 = 3;
-- label: noindex_5pct_v3
-- native: scan sw_fivepercent * fivepercent2 = 3
SELECT * FROM sw_fivepercent WHERE fivepercent2 = 3;
-- label: key_5pct_v4
-- native: keyeq sw_fivepercent 4
SELECT * FROM sw_fivepercent WHERE fivepercent1 = 4;
-- label: noindex_5pct_v4
-- native: scan sw_fivepercent * fivepercent2 = 4
SELECT * FROM sw_fivepercent WHERE fivepercent2 = 4;
-- label: key_5pct_v5
-- native: keyeq sw_fivepercent 5
SELECT * FROM sw_fivepercent WHERE fivepercent1 = 5;
-- label: noindex_5pct_v5
-- native: scan sw_fivepercent * fivepercent2 = 5
SELECT * FROM sw_fivepercent WHERE fivepercent2 = 5;
