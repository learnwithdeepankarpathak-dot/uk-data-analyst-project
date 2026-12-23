/* Data with Deepankar - End-to-end data analytics projects
   Project 1: ShopSmart UK - Sales and customer performance for a multi-channel retailer
   Run in SQL Server Management Studio, top to bottom. Instagram @datawithdeepankar */

CREATE DATABASE ShopSmartUKAnalytics;
GO
USE ShopSmartUKAnalytics;
GO

-- ============================================================
-- Step 1. Create the layers and load the raw data
-- ============================================================
CREATE SCHEMA stg;
GO
CREATE SCHEMA cln;
GO
CREATE SCHEMA dw;
GO
-- Bronze: raw files land as text, exactly as received
CREATE TABLE stg.Orders_raw (OrderID VARCHAR(20), OrderDate VARCHAR(20), CustomerID VARCHAR(20), ProductID VARCHAR(20),
  Qty VARCHAR(10), UnitPrice VARCHAR(20), Channel VARCHAR(20), City VARCHAR(40), Status VARCHAR(20));
CREATE TABLE stg.Products_raw (ProductID VARCHAR(20), ProductName VARCHAR(60), Category VARCHAR(40), Brand VARCHAR(40));
CREATE TABLE stg.Customers_raw (CustomerID VARCHAR(20), CustomerName VARCHAR(60), City VARCHAR(40), SignupDate VARCHAR(20));

INSERT INTO stg.Orders_raw VALUES
('O1001','2025-09-02','C01','P01','2','120','Online','Manchester','Delivered'),
('O1002','2025-09-03','C02','P03','1','450','Online','london','Delivered'),
('O1002','2025-09-03','C02','P03','1','450','Online','london','Delivered'),
('O1003','2025-09-10','C03','P02','3','80','Store','MANCHESTER ','Delivered'),
('O1004','2025-09-15','C01','P05','1','999','Online','Manchester','Returned'),
('O1005','2025-09-21','','P04','4','60','Store','Leeds','Delivered'),
('O1006','2025-09-28','C04','P06','2','350','Online','leeds','Delivered'),
('O1007','2025-10-01','C02','P01','5','120','Online','London','Delivered'),
('O1008','2025-10-04','C05','P03','2','450','Store','Manchester','Delivered'),
('O1009','NA','C03','P02','1','80','Store','Manchester','Delivered'),
('O1010','2025-10-12','C01','P04','6','60','Online','Manchester','Delivered'),
('O1011','2025-10-18','C06','P05','1','999','Online','London','Delivered'),
('O1012','2025-10-25','C04','P06','1','350','Online','Leeds','Returned'),
('O1013','2025-10-30','C05','P01','3','120','Store','manchester','Delivered');

INSERT INTO stg.Products_raw VALUES ('P01','Basmati Rice 5kg','Grocery','Harvest Lane'), ('P02','Red Lentils 1kg','Grocery','Harvest Lane'),
('P03','Stand Mixer','Home','KitchenPro'), ('P04','Bath Soap Pack','Personal Care','Fresha'), ('P05','Air Fryer','Home','KitchenPro'), ('P06','Shampoo 500ml','Personal Care','Fresha');
INSERT INTO stg.Customers_raw VALUES ('C01','Emily Clarke','Manchester','2025-01-10'), ('C02','James Wilson','London','2025-03-02'), ('C03','Aisha Khan','Manchester','2025-06-15'),
('C04','Oliver Brown','Leeds','2025-07-01'), ('C05','Sophie Taylor','Manchester','2025-08-20'), ('C06','Harry Patel','London','2025-09-30');
GO

-- ============================================================
-- Step 2. Profile the raw data before cleaning
-- ============================================================
SELECT COUNT(*) AS RawRows,
       COUNT(DISTINCT OrderID) AS DistinctOrders,
       SUM(CASE WHEN TRY_CONVERT(DATE, OrderDate) IS NULL THEN 1 ELSE 0 END) AS BadDates,
       SUM(CASE WHEN NULLIF(LTRIM(RTRIM(CustomerID)), '') IS NULL THEN 1 ELSE 0 END) AS NoCustomer
FROM   stg.Orders_raw;
GO

-- ============================================================
-- Step 3. Clean into the silver layer
-- ============================================================
CREATE TABLE cln.Orders (OrderID VARCHAR(20), OrderDate DATE, CustomerID VARCHAR(20), ProductID VARCHAR(20),
  Qty INT, UnitPrice DECIMAL(10,2), Channel VARCHAR(20), City VARCHAR(40), Status VARCHAR(20));

-- remove exact duplicates, fix types, standardise text, keep rows with a valid date
INSERT INTO cln.Orders
SELECT OrderID, OrderDate, CustomerID, ProductID, Qty, UnitPrice, Channel, City, Status
FROM  (SELECT OrderID,
              TRY_CONVERT(DATE, OrderDate)                       AS OrderDate,
              COALESCE(NULLIF(LTRIM(RTRIM(CustomerID)), ''), 'WALKIN') AS CustomerID,
              ProductID,
              TRY_CONVERT(INT, Qty)                              AS Qty,
              TRY_CONVERT(DECIMAL(10,2), UnitPrice)              AS UnitPrice,
              Channel,
              CONCAT(UPPER(LEFT(LTRIM(RTRIM(City)), 1)), LOWER(SUBSTRING(LTRIM(RTRIM(City)), 2, 40))) AS City,
              Status,
              ROW_NUMBER() OVER (PARTITION BY OrderID, ProductID ORDER BY OrderID) AS rn
       FROM   stg.Orders_raw) r
WHERE  rn = 1 AND OrderDate IS NOT NULL;

-- rows we could not load go to a reject list for the business to fix
SELECT OrderID, OrderDate AS RawDate, 'Invalid date' AS Reason
FROM   stg.Orders_raw
WHERE  TRY_CONVERT(DATE, OrderDate) IS NULL;
GO

-- ============================================================
-- Step 4. Build the gold layer (star schema)
-- ============================================================
CREATE TABLE dw.DimProduct (ProductKey INT PRIMARY KEY, ProductID VARCHAR(20), ProductName VARCHAR(60), Category VARCHAR(40), Brand VARCHAR(40));
INSERT INTO dw.DimProduct
SELECT ROW_NUMBER() OVER (ORDER BY ProductID), ProductID, ProductName, Category, Brand FROM stg.Products_raw;

CREATE TABLE dw.DimCustomer (CustomerKey INT PRIMARY KEY, CustomerID VARCHAR(20), CustomerName VARCHAR(60), City VARCHAR(40));
INSERT INTO dw.DimCustomer VALUES (0, 'WALKIN', 'Walk-in customer', 'Unknown');
INSERT INTO dw.DimCustomer
SELECT ROW_NUMBER() OVER (ORDER BY CustomerID), CustomerID, CustomerName, City FROM stg.Customers_raw;

CREATE TABLE dw.DimDate (DateKey INT PRIMARY KEY, FullDate DATE, MonthStart DATE, MonthName VARCHAR(10), YearNo INT);
WITH d AS (SELECT CAST('2025-09-01' AS DATE) AS FullDate
           UNION ALL SELECT DATEADD(day, 1, FullDate) FROM d WHERE FullDate < '2025-10-31')
INSERT INTO dw.DimDate
SELECT YEAR(FullDate) * 10000 + MONTH(FullDate) * 100 + DAY(FullDate), FullDate,
       DATEFROMPARTS(YEAR(FullDate), MONTH(FullDate), 1),
       CASE MONTH(FullDate) WHEN 9 THEN 'Sep' WHEN 10 THEN 'Oct' END, YEAR(FullDate)
FROM   d;

CREATE TABLE dw.FactSales (OrderID VARCHAR(20), DateKey INT, CustomerKey INT, ProductKey INT, Channel VARCHAR(20), City VARCHAR(40),
  Qty INT, UnitPrice DECIMAL(10,2), LineAmount DECIMAL(12,2), IsReturn INT);
INSERT INTO dw.FactSales
SELECT o.OrderID, YEAR(o.OrderDate) * 10000 + MONTH(o.OrderDate) * 100 + DAY(o.OrderDate),
       COALESCE(c.CustomerKey, 0), p.ProductKey, o.Channel, o.City,
       o.Qty, o.UnitPrice, o.Qty * o.UnitPrice,
       CASE WHEN o.Status = 'Returned' THEN 1 ELSE 0 END
FROM   cln.Orders o
LEFT   JOIN dw.DimCustomer c ON c.CustomerID = o.CustomerID
JOIN   dw.DimProduct p ON p.ProductID = o.ProductID;

SELECT COUNT(*) AS FactRows, SUM(LineAmount) AS GrossAmount FROM dw.FactSales;
GO

-- ============================================================
-- Step 5. KPI view for the dashboard
-- ============================================================
CREATE VIEW dw.vw_MonthlyKPI AS
SELECT d.MonthStart,
       SUM(CASE WHEN f.IsReturn = 0 THEN f.LineAmount ELSE 0 END) AS NetRevenue,
       COUNT(DISTINCT f.OrderID) AS Orders,
       COUNT(DISTINCT CASE WHEN f.IsReturn = 0 THEN f.OrderID END) AS DeliveredOrders,
       COUNT(DISTINCT CASE WHEN f.IsReturn = 1 THEN f.OrderID END) AS ReturnedOrders
FROM   dw.FactSales f
JOIN   dw.DimDate d ON d.DateKey = f.DateKey
GROUP  BY d.MonthStart;
GO
SELECT MonthStart, NetRevenue, Orders,
       CAST(NetRevenue / DeliveredOrders AS DECIMAL(10,2)) AS AOV,
       CAST(100.0 * ReturnedOrders / Orders AS DECIMAL(5,1)) AS ReturnRatePct,
       CAST(100.0 * (NetRevenue - LAG(NetRevenue) OVER (ORDER BY MonthStart))
            / LAG(NetRevenue) OVER (ORDER BY MonthStart) AS DECIMAL(6,1)) AS MoMGrowthPct
FROM   dw.vw_MonthlyKPI
ORDER  BY MonthStart;
GO

-- ============================================================
-- Step 6. Customer analysis: repeat rate and RFM segments
-- ============================================================
-- repeat customer rate (walk-ins excluded, returns don't count)
SELECT CAST(100.0 * SUM(CASE WHEN Orders >= 2 THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS RepeatRatePct
FROM  (SELECT CustomerKey, COUNT(DISTINCT OrderID) AS Orders
       FROM   dw.FactSales
       WHERE  IsReturn = 0 AND CustomerKey <> 0
       GROUP  BY CustomerKey) c;

-- RFM: recency, frequency, monetary, scored 1 to 3
WITH base AS (
    SELECT f.CustomerKey,
           DATEDIFF(day, MAX(d.FullDate), '2025-10-31') AS RecencyDays,
           COUNT(DISTINCT f.OrderID) AS Frequency,
           SUM(f.LineAmount) AS Monetary
    FROM   dw.FactSales f JOIN dw.DimDate d ON d.DateKey = f.DateKey
    WHERE  f.IsReturn = 0 AND f.CustomerKey <> 0
    GROUP  BY f.CustomerKey),
s AS (
    SELECT CustomerKey, RecencyDays, Frequency, Monetary,
           NTILE(3) OVER (ORDER BY RecencyDays DESC) AS R,
           NTILE(3) OVER (ORDER BY Frequency, Monetary) AS F,
           NTILE(3) OVER (ORDER BY Monetary) AS M
    FROM   base)
SELECT c.CustomerName, s.RecencyDays, s.Frequency, s.Monetary,
       CASE WHEN s.R + s.F + s.M >= 8 THEN 'Champion'
            WHEN s.R + s.F + s.M >= 6 THEN 'Loyal'
            WHEN s.R = 1 THEN 'At risk'
            ELSE 'Needs attention' END AS Segment
FROM   s JOIN dw.DimCustomer c ON c.CustomerKey = s.CustomerKey
ORDER  BY s.Monetary DESC;
GO

-- ============================================================
-- Step 7. Data quality checks before every release
-- ============================================================
SELECT 'Source orders (distinct)' AS CheckName, COUNT(DISTINCT OrderID) AS Value FROM stg.Orders_raw
UNION ALL SELECT 'Loaded orders', COUNT(DISTINCT OrderID) FROM dw.FactSales
UNION ALL SELECT 'Rejected orders', COUNT(*) FROM stg.Orders_raw WHERE TRY_CONVERT(DATE, OrderDate) IS NULL
UNION ALL SELECT 'Fact rows with no product', COUNT(*) FROM dw.FactSales WHERE ProductKey IS NULL
UNION ALL SELECT 'Duplicate order lines in fact', COUNT(*) FROM (SELECT OrderID, ProductKey FROM dw.FactSales GROUP BY OrderID, ProductKey HAVING COUNT(*) > 1) x;
GO
