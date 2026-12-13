/*
===============================================================================
  Project 2 : Supply Chain & Inventory Optimization (MS SQL Server)
  File      : sql/02_seed_data.sql
  Purpose   : Populates SupplyChainAnalyticsDB with realistic deterministic
              supply chain, procurement, inventory, and fulfillment data.
===============================================================================
*/

USE SupplyChainAnalyticsDB;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#Numbers') IS NOT NULL DROP TABLE #Numbers;

SELECT TOP (4000)
    ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n
INTO #Numbers
FROM sys.all_objects AS a
CROSS JOIN sys.all_objects AS b;

/* ---------------------------------------------------------------------------
   1. Suppliers (12 suppliers)
   --------------------------------------------------------------------------- */
INSERT INTO scm.Suppliers (SupplierCode, SupplierName, Country, CategorySpecialty, ContractLeadTimeDays, ReliabilityRating)
VALUES
('SUP-001', 'Apex Semiconductor Logistics', 'Taiwan',  'Electronics',    14, 4.85),
('SUP-002', 'Bharat Precision Hardware',    'India',   'Industrial',     10, 4.60),
('SUP-003', 'Shenzhen MicroTech Ltd',       'China',   'Electronics',    21, 3.90),
('SUP-004', 'Kaveri Homeware Exports',      'India',   'Home & Kitchen',  8, 4.70),
('SUP-005', 'Rhine Valley MedTech GmbH',    'Germany', 'Healthcare',     18, 4.92),
('SUP-006', 'Surat Textile Guild',          'India',   'Apparel',         7, 4.40),
('SUP-007', 'Mekong Industrial Components', 'Vietnam', 'Industrial',     16, 4.10),
('SUP-008', 'Deccan Pharma Supplies',       'India',   'Healthcare',      9, 4.55),
('SUP-009', 'Pacific Rim Consumer Goods',   'China',   'Home & Kitchen', 24, 3.65),
('SUP-010', 'Tiruppur Apparel Works',       'India',   'Apparel',         6, 4.75),
('SUP-011', 'Midwest Automation Parts',     'USA',     'Industrial',     20, 4.50),
('SUP-012', 'Seoul OptoDevices Corp',       'South Korea','Electronics', 15, 4.65);

/* ---------------------------------------------------------------------------
   2. Warehouses (5 regional fulfillment centers)
   --------------------------------------------------------------------------- */
INSERT INTO scm.Warehouses (WarehouseCode, WarehouseName, City, Region, CapacityUnits, DailyHoldingCost)
VALUES
('WH-DEL', 'NCR North Mega Hub',       'Gurugram',  'North',   150000, 18500.00),
('WH-MUM', 'Bhiwandi West Gateway',    'Mumbai',    'West',    180000, 22000.00),
('WH-BLR', 'Hosur South Tech Depot',   'Bengaluru', 'South',   140000, 17200.00),
('WH-KOL', 'Dankuni East Fulfillment', 'Kolkata',   'East',    100000, 12800.00),
('WH-BHO', 'Mandideep Central Hub',    'Bhopal',    'Central',  95000, 11400.00);

/* ---------------------------------------------------------------------------
   3. Products (60 SKUs across 5 categories with Pareto unit-price skew)
   --------------------------------------------------------------------------- */
INSERT INTO scm.Products (SKU, ProductName, Category, SubCategory, UnitCost, UnitPrice, ReorderPoint, SafetyStock, StandardLeadTimeDays)
SELECT
    'SKU-' + RIGHT('0000' + CAST(100 + num.n AS VARCHAR(5)), 4) AS SKU,
    CASE ((num.n - 1) % 5)
        WHEN 0 THEN 'Smart IoT Module Gen-' + CAST(num.n AS VARCHAR(3))
        WHEN 1 THEN 'Stainless Cookware Set v' + CAST(num.n AS VARCHAR(3))
        WHEN 2 THEN 'Performance Knit Jacket #' + CAST(num.n AS VARCHAR(3))
        WHEN 3 THEN 'CNC Torque Valve Type-' + CAST(num.n AS VARCHAR(3))
        ELSE        'Digital Pulse Oximeter M' + CAST(num.n AS VARCHAR(3))
    END AS ProductName,
    CASE ((num.n - 1) % 5)
        WHEN 0 THEN 'Electronics'
        WHEN 1 THEN 'Home & Kitchen'
        WHEN 2 THEN 'Apparel'
        WHEN 3 THEN 'Industrial'
        ELSE        'Healthcare'
    END AS Category,
    CASE ((num.n - 1) % 5)
        WHEN 0 THEN 'Smart Devices'
        WHEN 1 THEN 'Kitchen Appliances'
        WHEN 2 THEN 'Outerwear'
        WHEN 3 THEN 'Precision Valves'
        ELSE        'Diagnostics'
    END AS SubCategory,
    CAST(
        CASE
            WHEN num.n <= 12 THEN 3200 + (num.n * 450)   -- High-ticket Class A drivers
            WHEN num.n <= 30 THEN 950  + (num.n * 85)
            ELSE                  220  + (num.n * 25)
        END AS DECIMAL(12,2)
    ) AS UnitCost,
    CAST(
        CASE
            WHEN num.n <= 12 THEN ROUND((3200 + (num.n * 450)) * 1.42, 2)
            WHEN num.n <= 30 THEN ROUND((950  + (num.n * 85))  * 1.38, 2)
            ELSE                  ROUND((220  + (num.n * 25))  * 1.35, 2)
        END AS DECIMAL(12,2)
    ) AS UnitPrice,
    80 + ((num.n * 11) % 120) AS ReorderPoint,
    35 + ((num.n * 7)  % 50)  AS SafetyStock,
    7  + ((num.n * 3)  % 18)  AS StandardLeadTimeDays
FROM #Numbers AS num
WHERE num.n <= 60;

/* ---------------------------------------------------------------------------
   4. PurchaseOrders (450 supplier POs across 2026)
   --------------------------------------------------------------------------- */
INSERT INTO scm.PurchaseOrders (
    SupplierID, WarehouseID, ProductID, OrderDate,
    ExpectedDeliveryDate, ActualDeliveryDate,
    OrderedQty, ReceivedQty, UnitPurchaseCost, POStatus
)
SELECT
    ((num.n - 1) % 12) + 1 AS SupplierID,
    ((num.n * 3) % 5)  + 1 AS WarehouseID,
    p.ProductID,
    DATEADD(DAY, (num.n * 2) % 320, CAST('2026-01-05' AS DATE)) AS OrderDate,
    DATEADD(DAY,
        ((num.n * 2) % 320) + s.ContractLeadTimeDays,
        CAST('2026-01-05' AS DATE)
    ) AS ExpectedDeliveryDate,
    CASE
        WHEN num.n % 19 = 0 THEN NULL  -- InTransit or Cancelled
        WHEN s.SupplierID IN (3, 9) OR num.n % 6 = 0
            -- Delayed supplier deliveries (+3 to +9 days late)
            THEN DATEADD(DAY, ((num.n * 2) % 320) + s.ContractLeadTimeDays + 3 + (num.n % 7), CAST('2026-01-05' AS DATE))
        ELSE
            DATEADD(DAY, ((num.n * 2) % 320) + s.ContractLeadTimeDays - (num.n % 3), CAST('2026-01-05' AS DATE))
    END AS ActualDeliveryDate,
    120 + ((num.n * 17) % 380) AS OrderedQty,
    CASE
        WHEN num.n % 19 = 0 THEN 0
        WHEN s.SupplierID IN (3, 9) AND num.n % 4 = 0
            THEN CAST((120 + ((num.n * 17) % 380)) * 0.85 AS INT)  -- Short shipment
        ELSE 120 + ((num.n * 17) % 380)
    END AS ReceivedQty,
    p.UnitCost AS UnitPurchaseCost,
    CASE
        WHEN num.n % 38 = 0 THEN 'Cancelled'
        WHEN num.n % 19 = 0 THEN 'InTransit'
        WHEN s.SupplierID IN (3, 9) OR num.n % 6 = 0 THEN 'Delayed'
        ELSE 'Received'
    END AS POStatus
FROM #Numbers AS num
JOIN scm.Products  AS p ON p.ProductID  = 101 + ((num.n - 1) % 60)
JOIN scm.Suppliers AS s ON s.SupplierID = ((num.n - 1) % 12) + 1
WHERE num.n <= 450;

/* ---------------------------------------------------------------------------
   5. InventoryLevels (Snapshots at 2026-10-31 and 2026-11-30 across 5 WH x 60 SKUs)
   --------------------------------------------------------------------------- */
;WITH WhProd AS (
    SELECT
        w.WarehouseID,
        p.ProductID,
        p.ReorderPoint,
        p.SafetyStock,
        ROW_NUMBER() OVER (ORDER BY w.WarehouseID, p.ProductID) AS rn
    FROM scm.Warehouses AS w
    CROSS JOIN scm.Products AS p
)
INSERT INTO scm.InventoryLevels (WarehouseID, ProductID, SnapshotDate, OnHandQty, ReservedQty, DamagedQty)
-- Prior month snapshot
SELECT
    WarehouseID,
    ProductID,
    CAST('2026-10-31' AS DATE),
    150 + ((rn * 23) % 400) AS OnHandQty,
    15  + ((rn * 5) % 40)   AS ReservedQty,
    rn % 6                  AS DamagedQty
FROM WhProd
UNION ALL
-- Current snapshot (includes intentional low-stock/stockout & overstocked dead-stock SKUs)
SELECT
    WarehouseID,
    ProductID,
    CAST('2026-11-30' AS DATE),
    CASE
        WHEN rn % 11 = 0 THEN 12 + (rn % 20)                  -- Critical stockout risk (< SafetyStock)
        WHEN rn % 7  = 0 THEN ReorderPoint - 5                -- Below ReorderPoint
        WHEN ProductID >= 155 THEN 520 + (rn % 180)           -- High stock for slow-moving/dead-stock SKUs
        ELSE 140 + ((rn * 19) % 360)
    END AS OnHandQty,
    CASE
        WHEN rn % 11 = 0 THEN 4
        ELSE 12 + ((rn * 3) % 35)
    END AS ReservedQty,
    rn % 5 AS DamagedQty
FROM WhProd;

/* ---------------------------------------------------------------------------
   6. CustomerOrders (1,200 orders across Dec 2025 - Nov 2026)
   --------------------------------------------------------------------------- */
INSERT INTO scm.CustomerOrders (
    WarehouseID, OrderDate, ShippedDate, PromisedDeliveryDate, DeliveredDate,
    OrderStatus, DestinationCity, Region, ShippingCarrier
)
SELECT
    w.WarehouseID,
    DATEADD(DAY, (num.n * 3) % 360, CAST('2025-12-01' AS DATE)) AS OrderDate,
    CASE
        WHEN num.n % 24 = 0 THEN NULL  -- Cancelled/Processing
        ELSE DATEADD(DAY, ((num.n * 3) % 360) + (num.n % 3), CAST('2025-12-01' AS DATE))
    END AS ShippedDate,
    DATEADD(DAY, ((num.n * 3) % 360) + 5, CAST('2025-12-01' AS DATE)) AS PromisedDeliveryDate,
    CASE
        WHEN num.n % 24 = 0 OR num.n % 31 = 0 THEN NULL
        WHEN num.n % 8 = 0
            -- Late carrier delivery (+2 to +5 days past promised)
            THEN DATEADD(DAY, ((num.n * 3) % 360) + 7 + (num.n % 4), CAST('2025-12-01' AS DATE))
        ELSE DATEADD(DAY, ((num.n * 3) % 360) + 3 + (num.n % 3), CAST('2025-12-01' AS DATE))
    END AS DeliveredDate,
    CASE
        WHEN num.n % 24 = 0 THEN 'Cancelled'
        WHEN num.n % 31 = 0 THEN 'Processing'
        WHEN num.n % 17 = 0 THEN 'Returned'
        ELSE 'Delivered'
    END AS OrderStatus,
    w.City AS DestinationCity,
    w.Region,
    CASE num.n % 5
        WHEN 0 THEN 'BlueDart'
        WHEN 1 THEN 'Delhivery'
        WHEN 2 THEN 'FedEx'
        WHEN 3 THEN 'DHL'
        ELSE 'XpressBees'
    END AS ShippingCarrier
FROM #Numbers AS num
JOIN scm.Warehouses AS w ON w.WarehouseID = ((num.n - 1) % 5) + 1
WHERE num.n <= 1200;

/* ---------------------------------------------------------------------------
   7. OrderItems (2,400 line items; SKUs 155-160 intentionally cease orders after Aug 2026)
   --------------------------------------------------------------------------- */
;WITH LineGen AS (
    SELECT
        o.OrderID,
        o.OrderDate,
        slot.SlotNo,
        -- Skew demand toward SKUs 101-112 for Pareto A-tier concentration
        CASE
            WHEN ((o.OrderID + slot.SlotNo * 7) % 10) < 5
                THEN 101 + ((o.OrderID + slot.SlotNo) % 12)
            WHEN o.OrderDate < '2026-08-15'
                THEN 101 + ((o.OrderID * 3 + slot.SlotNo * 11) % 60)
            ELSE
                -- Leave ProductID 155..160 unsold for >100 days to surface real dead stock
                101 + ((o.OrderID * 3 + slot.SlotNo * 11) % 54)
        END AS ChosenProductID
    FROM scm.CustomerOrders AS o
    CROSS JOIN (VALUES (1), (2)) AS slot(SlotNo)
)
INSERT INTO scm.OrderItems (OrderID, ProductID, Quantity, UnitPrice, DiscountPct)
SELECT
    lg.OrderID,
    p.ProductID,
    CASE
        WHEN p.ProductID <= 112 THEN 6 + ((lg.OrderID + lg.SlotNo) % 18)
        ELSE 1 + ((lg.OrderID + lg.SlotNo) % 7)
    END AS Quantity,
    p.UnitPrice,
    CAST(((lg.OrderID + lg.SlotNo) % 4) * 5.0 AS DECIMAL(5,2)) AS DiscountPct
FROM LineGen AS lg
JOIN scm.Products AS p ON p.ProductID = lg.ChosenProductID;

DROP TABLE #Numbers;

PRINT 'Seed data inserted successfully into SupplyChainAnalyticsDB.';
GO
