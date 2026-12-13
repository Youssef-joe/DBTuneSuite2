-- label: key_1pct_v1
-- native: keyeq sw_onepercent 1
SELECT * FROM sw_onepercent WHERE onepercent1 = 1;
-- label: noindex_1pct_v1
-- native: scan sw_onepercent * onepercent2 = 1
SELECT * FROM sw_onepercent WHERE onepercent2 = 1;
-- label: key_1pct_v2
-- native: keyeq sw_onepercent 2
SELECT * FROM sw_onepercent WHERE onepercent1 = 2;
-- label: noindex_1pct_v2
-- native: scan sw_onepercent * onepercent2 = 2
SELECT * FROM sw_onepercent WHERE onepercent2 = 2;
-- label: key_1pct_v3
-- native: keyeq sw_onepercent 3
SELECT * FROM sw_onepercent WHERE onepercent1 = 3;
-- label: noindex_1pct_v3
-- native: scan sw_onepercent * onepercent2 = 3
SELECT * FROM sw_onepercent WHERE onepercent2 = 3;
-- label: key_1pct_v4
-- native: keyeq sw_onepercent 4
SELECT * FROM sw_onepercent WHERE onepercent1 = 4;
-- label: noindex_1pct_v4
-- native: scan sw_onepercent * onepercent2 = 4
SELECT * FROM sw_onepercent WHERE onepercent2 = 4;
-- label: key_1pct_v5
-- native: keyeq sw_onepercent 5
SELECT * FROM sw_onepercent WHERE onepercent1 = 5;
-- label: noindex_1pct_v5
-- native: scan sw_onepercent * onepercent2 = 5
SELECT * FROM sw_onepercent WHERE onepercent2 = 5;
