-- label: Query on the join
-- native: mvjoin
SELECT orders.vendor, sum(orders.quantity * item.price) FROM orders, item WHERE orders.itemnum = item.itemnum GROUP BY orders.vendor;
-- label: Query on the materialized view
-- native: scan vendoroutstanding *
SELECT * FROM vendoroutstanding;
