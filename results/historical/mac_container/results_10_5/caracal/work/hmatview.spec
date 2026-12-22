TABLE|orders|/root/dbt/data/container_results/hist_data/orders_5.csv|,|0|ordernum|ordernum:INT,itemnum:INT,quantity:INT,storeid:INT,vendor:TEXT
TABLE|item|/root/dbt/data/container_results/hist_data/mvitem_5.csv|,|0|itemnum|itemnum:INT,price:REAL
DERIVED|vendoroutstanding|vendor|vendor:TEXT,amount:REAL|SELECT vendor, sum(quantity * price) FROM orders, item WHERE orders.itemnum = item.itemnum GROUP BY vendor
