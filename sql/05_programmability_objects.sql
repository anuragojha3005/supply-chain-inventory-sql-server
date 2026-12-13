/*
===============================================================================
  Project 2 : Supply Chain & Inventory Optimization (MS SQL Server)
  File      : sql/05_programmability_objects.sql
  Purpose   : Analytical Views, Scalar & Table-Valued Functions, Stored
              Procedure with TRY...CATCH for reorder generation, and Trigger.
===============================================================================
*/

USE SupplyChainAnalyticsDB;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

/* ---------------------------------------------------------------------------
   1. View: Latest Inventory Health Overview
   --------------------------------------------------------------------------- */
CREATE OR ALTER VIEW analytics.vw_InventoryHealthOverview
AS
SELECT
    w.WarehouseCode,
    w.WarehouseName,
    w.Region,
    p.SKU,
    p.ProductName,
    p.Category,
    i.SnapshotDate,
    i.OnHandQty,
    i.ReservedQty,
    i.DamagedQty,
    i.AvailableQty,
    p.ReorderPoint,
    p.SafetyStock,
    CAST(i.OnHandQty * p.UnitCost AS DECIMAL(14,2)) AS StockCostValue,
    CASE
        WHEN i.AvailableQty <= p.SafetyStock  THEN 'CRITICAL'
        WHEN i.AvailableQty <= p.ReorderPoint THEN 'LOW_STOCK'
        ELSE 'HEALTHY'
    END AS StockHealthStatus
FROM scm.InventoryLevels AS i
JOIN scm.Warehouses AS w ON w.WarehouseID = i.WarehouseID
JOIN scm.Products   AS p ON p.ProductID   = i.ProductID
WHERE i.SnapshotDate = (SELECT MAX(SnapshotDate) FROM scm.InventoryLevels);
GO

/* ---------------------------------------------------------------------------
   2. View: Supplier Scorecard Summary
   --------------------------------------------------------------------------- */
CREATE OR ALTER VIEW analytics.vw_SupplierScorecard
AS
SELECT
    s.SupplierID,
    s.SupplierCode,
    s.SupplierName,
    s.Country,
    s.CategorySpecialty,
    s.ContractLeadTimeDays,
    COUNT(po.POID) AS TotalPOs,
    CAST(AVG(DATEDIFF(DAY, po.OrderDate, po.ActualDeliveryDate) * 1.0) AS DECIMAL(6,2)) AS AvgLeadTimeDays,
    CAST(
        100.0 * SUM(CASE WHEN po.ActualDeliveryDate <= po.ExpectedDeliveryDate AND po.ReceivedQty >= po.OrderedQty THEN 1 ELSE 0 END)
        / NULLIF(COUNT(po.POID), 0)
        AS DECIMAL(5,2)
    ) AS OTIF_Pct
FROM scm.Suppliers AS s
LEFT JOIN scm.PurchaseOrders AS po
    ON po.SupplierID = s.SupplierID
   AND po.POStatus IN ('Received', 'Delayed')
   AND po.ActualDeliveryDate IS NOT NULL
GROUP BY
    s.SupplierID, s.SupplierCode, s.SupplierName,
    s.Country, s.CategorySpecialty, s.ContractLeadTimeDays;
GO

/* ---------------------------------------------------------------------------
   3. Scalar Function: Estimated Days of Supply for a Warehouse + Product
   --------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION analytics.fn_GetDaysOfSupply (
    @WarehouseID INT,
    @ProductID   INT
)
RETURNS DECIMAL(8,1)
AS
BEGIN
    DECLARE @LatestDate DATE;
    DECLARE @AvailableQty INT;
    DECLARE @AvgDailyDemand DECIMAL(10,4);

    SELECT @LatestDate = MAX(SnapshotDate) FROM scm.InventoryLevels;

    SELECT @AvailableQty = AvailableQty
    FROM scm.InventoryLevels
    WHERE WarehouseID = @WarehouseID
      AND ProductID   = @ProductID
      AND SnapshotDate = @LatestDate;

    SELECT @AvgDailyDemand = COALESCE(SUM(oi.Quantity) / 60.0, 0.0)
    FROM scm.OrderItems AS oi
    JOIN scm.CustomerOrders AS o ON o.OrderID = oi.OrderID
    WHERE o.WarehouseID = @WarehouseID
      AND oi.ProductID  = @ProductID
      AND o.OrderStatus NOT IN ('Cancelled', 'Returned')
      AND o.OrderDate > DATEADD(DAY, -60, @LatestDate)
      AND o.OrderDate <= @LatestDate;

    IF @AvailableQty IS NULL
        RETURN NULL;

    IF @AvgDailyDemand <= 0
        RETURN 999.9;

    RETURN CAST(@AvailableQty / @AvgDailyDemand AS DECIMAL(8,1));
END;
GO

/* ---------------------------------------------------------------------------
   4. Inline Table-Valued Function: Top N Revenue Products by Warehouse
   --------------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION analytics.fn_TopProductsByWarehouse (
    @WarehouseID INT,
    @TopN        INT = 5
)
RETURNS TABLE
AS
RETURN
(
    SELECT TOP (@TopN)
        w.WarehouseCode,
        p.SKU,
        p.ProductName,
        p.Category,
        SUM(oi.Quantity)    AS UnitsSold,
        SUM(oi.LineRevenue) AS TotalRevenue
    FROM scm.OrderItems AS oi
    JOIN scm.CustomerOrders AS o ON o.OrderID     = oi.OrderID
    JOIN scm.Warehouses     AS w ON w.WarehouseID = o.WarehouseID
    JOIN scm.Products       AS p ON p.ProductID   = oi.ProductID
    WHERE o.WarehouseID = @WarehouseID
      AND o.OrderStatus NOT IN ('Cancelled', 'Returned')
    GROUP BY w.WarehouseCode, p.SKU, p.ProductName, p.Category
    ORDER BY TotalRevenue DESC
);
GO

/* ---------------------------------------------------------------------------
   5. Trigger: Auto-Flag Low Stock on Latest Snapshot Insert/Update
   --------------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER scm.trg_AutoFlagLowStock
ON scm.InventoryLevels
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO analytics.ReorderAlerts (WarehouseID, ProductID, OnHandQty, ReorderPoint, SuggestedOrderQty, AlertSeverity)
    SELECT
        i.WarehouseID,
        i.ProductID,
        i.OnHandQty,
        p.ReorderPoint,
        (p.ReorderPoint + p.SafetyStock) - i.OnHandQty AS SuggestedOrderQty,
        CASE
            WHEN i.OnHandQty <= p.SafetyStock THEN 'CRITICAL'
            ELSE 'HIGH'
        END AS AlertSeverity
    FROM inserted AS i
    JOIN scm.Products AS p ON p.ProductID = i.ProductID
    WHERE i.OnHandQty <= p.ReorderPoint;
END;
GO

/* ---------------------------------------------------------------------------
   6. Stored Procedure: Generate Reorder Recommendations for Low-Stock SKUs
   --------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE analytics.usp_GenerateReorderAlerts
    @TargetDaysCover INT = 30
AS
BEGIN
    SET NOCOUNT ON;

    IF @TargetDaysCover < 7
    BEGIN
        RAISERROR('@TargetDaysCover must be at least 7 days.', 16, 1);
        RETURN;
    END;

    BEGIN TRY
        BEGIN TRANSACTION;

        DECLARE @LatestDate DATE = (SELECT MAX(SnapshotDate) FROM scm.InventoryLevels);

        ;WITH TrailingDemand AS (
            SELECT
                o.WarehouseID,
                oi.ProductID,
                COALESCE(SUM(oi.Quantity) / 60.0, 0.0) AS AvgDailyDemand
            FROM scm.OrderItems AS oi
            JOIN scm.CustomerOrders AS o ON o.OrderID = oi.OrderID
            WHERE o.OrderStatus NOT IN ('Cancelled', 'Returned')
              AND o.OrderDate > DATEADD(DAY, -60, @LatestDate)
              AND o.OrderDate <= @LatestDate
            GROUP BY o.WarehouseID, oi.ProductID
        ),
        AlertsToInsert AS (
            SELECT
                i.WarehouseID,
                i.ProductID,
                i.OnHandQty,
                p.ReorderPoint,
                CAST(
                    CASE
                        WHEN (COALESCE(td.AvgDailyDemand, 1.0) * @TargetDaysCover + p.SafetyStock) - i.AvailableQty > 0
                            THEN CEILING((COALESCE(td.AvgDailyDemand, 1.0) * @TargetDaysCover + p.SafetyStock) - i.AvailableQty)
                        ELSE p.ReorderPoint
                    END AS INT
                ) AS SuggestedOrderQty,
                CASE
                    WHEN i.AvailableQty <= p.SafetyStock THEN 'CRITICAL'
                    WHEN i.AvailableQty <= p.ReorderPoint THEN 'HIGH'
                    ELSE 'MEDIUM'
                END AS AlertSeverity
            FROM scm.InventoryLevels AS i
            JOIN scm.Products AS p ON p.ProductID = i.ProductID
            LEFT JOIN TrailingDemand AS td
                ON td.WarehouseID = i.WarehouseID AND td.ProductID = i.ProductID
            WHERE i.SnapshotDate = @LatestDate
              AND i.AvailableQty <= p.ReorderPoint
        )
        INSERT INTO analytics.ReorderAlerts (WarehouseID, ProductID, OnHandQty, ReorderPoint, SuggestedOrderQty, AlertSeverity)
        SELECT
            WarehouseID, ProductID, OnHandQty, ReorderPoint, SuggestedOrderQty, AlertSeverity
        FROM AlertsToInsert;

        DECLARE @GeneratedCount INT = @@ROWCOUNT;

        COMMIT TRANSACTION;

        SELECT
            @GeneratedCount AS ReorderAlertsGenerated,
            @LatestDate     AS SnapshotEvaluated,
            @TargetDaysCover AS TargetDaysCover;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

PRINT 'Programmability objects created successfully for SupplyChainAnalyticsDB.';
GO
