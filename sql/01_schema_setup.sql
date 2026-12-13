/*
===============================================================================
  Project 2 : Supply Chain & Inventory Optimization (MS SQL Server)
  File      : sql/01_schema_setup.sql
  Purpose   : Creates SupplyChainAnalyticsDB, schemas (scm, analytics),
              normalized tables, computed columns, constraints, and indexes.
  Target    : Microsoft SQL Server (2016+ / 2022 / 2025 Express)
===============================================================================
*/

USE master;
GO

IF DB_ID(N'SupplyChainAnalyticsDB') IS NOT NULL
BEGIN
    ALTER DATABASE SupplyChainAnalyticsDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE SupplyChainAnalyticsDB;
END;
GO

CREATE DATABASE SupplyChainAnalyticsDB;
GO

USE SupplyChainAnalyticsDB;
GO

SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

CREATE SCHEMA scm;
GO

CREATE SCHEMA analytics;
GO

/* ---------------------------------------------------------------------------
   1. scm.Suppliers
   --------------------------------------------------------------------------- */
CREATE TABLE scm.Suppliers (
    SupplierID           INT IDENTITY(1,1) PRIMARY KEY,
    SupplierCode         VARCHAR(15)   NOT NULL UNIQUE,
    SupplierName         VARCHAR(100)  NOT NULL,
    Country              VARCHAR(60)   NOT NULL,
    CategorySpecialty    VARCHAR(40)   NOT NULL,
    ContractLeadTimeDays SMALLINT      NOT NULL CHECK (ContractLeadTimeDays BETWEEN 1 AND 120),
    ReliabilityRating    DECIMAL(3,2)  NOT NULL CHECK (ReliabilityRating BETWEEN 1.00 AND 5.00)
);
GO

/* ---------------------------------------------------------------------------
   2. scm.Warehouses
   --------------------------------------------------------------------------- */
CREATE TABLE scm.Warehouses (
    WarehouseID      INT IDENTITY(1,1) PRIMARY KEY,
    WarehouseCode    VARCHAR(15)   NOT NULL UNIQUE,
    WarehouseName    VARCHAR(100)  NOT NULL,
    City             VARCHAR(60)   NOT NULL,
    Region           VARCHAR(30)   NOT NULL CHECK (Region IN ('North', 'South', 'East', 'West', 'Central')),
    CapacityUnits    INT           NOT NULL CHECK (CapacityUnits > 0),
    DailyHoldingCost DECIMAL(10,2) NOT NULL CHECK (DailyHoldingCost >= 0)
);
GO

/* ---------------------------------------------------------------------------
   3. scm.Products
   --------------------------------------------------------------------------- */
CREATE TABLE scm.Products (
    ProductID            INT IDENTITY(101,1) PRIMARY KEY,
    SKU                  VARCHAR(20)   NOT NULL UNIQUE,
    ProductName          VARCHAR(120)  NOT NULL,
    Category             VARCHAR(40)   NOT NULL CHECK (Category IN ('Electronics', 'Home & Kitchen', 'Apparel', 'Industrial', 'Healthcare')),
    SubCategory          VARCHAR(50)   NOT NULL,
    UnitCost             DECIMAL(12,2) NOT NULL CHECK (UnitCost > 0),
    UnitPrice            DECIMAL(12,2) NOT NULL CHECK (UnitPrice > 0),
    ReorderPoint         INT           NOT NULL CHECK (ReorderPoint >= 0),
    SafetyStock          INT           NOT NULL CHECK (SafetyStock >= 0),
    StandardLeadTimeDays SMALLINT      NOT NULL CHECK (StandardLeadTimeDays BETWEEN 1 AND 90)
);
GO

/* ---------------------------------------------------------------------------
   4. scm.PurchaseOrders
   --------------------------------------------------------------------------- */
CREATE TABLE scm.PurchaseOrders (
    POID                 INT IDENTITY(10001,1) PRIMARY KEY,
    SupplierID           INT           NOT NULL,
    WarehouseID          INT           NOT NULL,
    ProductID            INT           NOT NULL,
    OrderDate            DATE          NOT NULL,
    ExpectedDeliveryDate DATE          NOT NULL,
    ActualDeliveryDate   DATE          NULL,
    OrderedQty           INT           NOT NULL CHECK (OrderedQty > 0),
    ReceivedQty          INT           NOT NULL DEFAULT 0 CHECK (ReceivedQty >= 0),
    UnitPurchaseCost     DECIMAL(12,2) NOT NULL CHECK (UnitPurchaseCost > 0),
    POStatus             VARCHAR(20)   NOT NULL CHECK (POStatus IN ('Received', 'InTransit', 'Delayed', 'Cancelled')),
    CONSTRAINT FK_PO_Suppliers  FOREIGN KEY (SupplierID)  REFERENCES scm.Suppliers(SupplierID),
    CONSTRAINT FK_PO_Warehouses FOREIGN KEY (WarehouseID) REFERENCES scm.Warehouses(WarehouseID),
    CONSTRAINT FK_PO_Products   FOREIGN KEY (ProductID)   REFERENCES scm.Products(ProductID)
);
GO

/* ---------------------------------------------------------------------------
   5. scm.InventoryLevels
   --------------------------------------------------------------------------- */
CREATE TABLE scm.InventoryLevels (
    InventoryID   INT IDENTITY(1,1) PRIMARY KEY,
    WarehouseID   INT  NOT NULL,
    ProductID     INT  NOT NULL,
    SnapshotDate  DATE NOT NULL,
    OnHandQty     INT  NOT NULL CHECK (OnHandQty >= 0),
    ReservedQty   INT  NOT NULL DEFAULT 0 CHECK (ReservedQty >= 0),
    DamagedQty    INT  NOT NULL DEFAULT 0 CHECK (DamagedQty >= 0),
    AvailableQty  AS (OnHandQty - ReservedQty - DamagedQty) PERSISTED,
    CONSTRAINT CK_Inventory_Allocation CHECK (ReservedQty + DamagedQty <= OnHandQty),
    CONSTRAINT UQ_Warehouse_Product_Date UNIQUE (WarehouseID, ProductID, SnapshotDate),
    CONSTRAINT FK_Inv_Warehouses FOREIGN KEY (WarehouseID) REFERENCES scm.Warehouses(WarehouseID),
    CONSTRAINT FK_Inv_Products   FOREIGN KEY (ProductID)   REFERENCES scm.Products(ProductID)
);
GO

/* ---------------------------------------------------------------------------
   6. scm.CustomerOrders
   --------------------------------------------------------------------------- */
CREATE TABLE scm.CustomerOrders (
    OrderID              INT IDENTITY(50001,1) PRIMARY KEY,
    WarehouseID          INT          NOT NULL,
    OrderDate            DATE         NOT NULL,
    ShippedDate          DATE         NULL,
    PromisedDeliveryDate DATE         NOT NULL,
    DeliveredDate        DATE         NULL,
    OrderStatus          VARCHAR(20)  NOT NULL CHECK (OrderStatus IN ('Delivered', 'Shipped', 'Processing', 'Cancelled', 'Returned')),
    DestinationCity      VARCHAR(60)  NOT NULL,
    Region               VARCHAR(30)  NOT NULL,
    ShippingCarrier      VARCHAR(40)  NOT NULL CHECK (ShippingCarrier IN ('BlueDart', 'Delhivery', 'FedEx', 'DHL', 'XpressBees')),
    CONSTRAINT FK_Orders_Warehouses FOREIGN KEY (WarehouseID) REFERENCES scm.Warehouses(WarehouseID)
);
GO

/* ---------------------------------------------------------------------------
   7. scm.OrderItems
   --------------------------------------------------------------------------- */
CREATE TABLE scm.OrderItems (
    OrderItemID  BIGINT IDENTITY(1,1) PRIMARY KEY,
    OrderID      INT           NOT NULL,
    ProductID    INT           NOT NULL,
    Quantity     INT           NOT NULL CHECK (Quantity > 0),
    UnitPrice    DECIMAL(12,2) NOT NULL CHECK (UnitPrice > 0),
    DiscountPct  DECIMAL(5,2)  NOT NULL DEFAULT 0.00 CHECK (DiscountPct BETWEEN 0.00 AND 60.00),
    LineRevenue  AS (CAST(Quantity * UnitPrice * (1.0 - DiscountPct / 100.0) AS DECIMAL(14,2))) PERSISTED,
    CONSTRAINT FK_OrderItems_Orders   FOREIGN KEY (OrderID)   REFERENCES scm.CustomerOrders(OrderID),
    CONSTRAINT FK_OrderItems_Products FOREIGN KEY (ProductID) REFERENCES scm.Products(ProductID)
);
GO

/* ---------------------------------------------------------------------------
   8. analytics.ReorderAlerts
   --------------------------------------------------------------------------- */
CREATE TABLE analytics.ReorderAlerts (
    AlertID           INT IDENTITY(1,1) PRIMARY KEY,
    WarehouseID       INT          NOT NULL,
    ProductID         INT          NOT NULL,
    OnHandQty         INT          NOT NULL,
    ReorderPoint      INT          NOT NULL,
    SuggestedOrderQty INT          NOT NULL,
    AlertSeverity     VARCHAR(20)  NOT NULL CHECK (AlertSeverity IN ('CRITICAL', 'HIGH', 'MEDIUM')),
    CreatedAt         DATETIME2(0) NOT NULL DEFAULT SYSDATETIME()
);
GO

/* ---------------------------------------------------------------------------
   Strategic Analytical Indexes
   --------------------------------------------------------------------------- */
CREATE NONCLUSTERED INDEX IX_PO_Supplier_Dates
    ON scm.PurchaseOrders (SupplierID, OrderDate) INCLUDE (ExpectedDeliveryDate, ActualDeliveryDate, OrderedQty, ReceivedQty, POStatus);

CREATE NONCLUSTERED INDEX IX_Inv_Snapshot_Warehouse
    ON scm.InventoryLevels (SnapshotDate, WarehouseID) INCLUDE (ProductID, OnHandQty, AvailableQty);

CREATE NONCLUSTERED INDEX IX_Orders_Date_Warehouse
    ON scm.CustomerOrders (OrderDate, WarehouseID) INCLUDE (OrderStatus, ShippingCarrier, PromisedDeliveryDate, DeliveredDate);

CREATE NONCLUSTERED INDEX IX_OrderItems_Product
    ON scm.OrderItems (ProductID) INCLUDE (OrderID, Quantity, LineRevenue);
GO

PRINT 'Schema setup completed successfully for SupplyChainAnalyticsDB.';
GO
