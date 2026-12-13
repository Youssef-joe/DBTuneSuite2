-- label: account all columns
-- native: scan account *
SELECT * FROM account;
-- label: account id balance
-- native: scan account id,balance
SELECT id, balance FROM account;
-- label: account1 id balance
-- native: scan account1 id,balance
SELECT id, balance FROM account1;
