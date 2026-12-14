ALTER PROCEDURE sp_Trancy_ID_ProfitAndLossReport 
	@Period INT, 
	@CompanyPK UNIQUEIDENTIFIER, 
	@DepartmentList AS VARCHAR(8000), 
	@BranchList AS VARCHAR(8000), 
	@InclZeroBal CHAR(1), 
	@SummaryType CHAR(20), 
	@IncludeBudget CHAR(1), 
	@ReportType CHAR(3), 
	@Language CHAR(7), 
	@MultiLanguageBSHStartAccount VARCHAR(10), 
	@BudgetOnly CHAR(1), 
	@RollUp CHAR(1),
	@TSGroupBy VARCHAR(10),
	@Nature CHAR(1),
	@TransactionCategory varchar(100),
	@BranchManagementCode VARCHAR(3) = NULL,
	@SplitDebitCredit char(1) = 'Y',
	@AltAccountsListFromPeriodAnalysis varchar(max) = NULL,

	-- Used by PeriodAnalysis to bypass queries which aren't required.
	-- Uses a delimited string to opt-out of certain columns: :CurrentPeriod:PeriodLastYear:YearToPeriod:LastYearToPeriod:TotalLastYear:
	@OnlyCalculationsForPeriodAnalysis varchar(200) = NULL
AS
--------------------------------------------------------------------------------------------
--@ReportType : 'PNL', 'BSH', 'TBS'
--@SummaryType : 'TTLONLY', 'NETONLY'
--@Language : '' = AUS, 'ZH-CN' = China
--------------------------------------------------------------------------------------------

DECLARE @PeriodYearEnd as int, @PeriodYear as int, @PeriodCurrentYearBegin as int
DECLARE @PeriodLastYearBegin as int, @PeriodLastYearEnd as int, @PeriodLastYear as int, @LastYear as int
DECLARE @BranchCode as char(3), @BranchName as nvarchar(50), @DepartmentCode as char(3), @TTL as int
DECLARE @AccountNumber as VARCHAR(11), @LastTTLAccNumber as VARCHAR(11), @AccountPK UNIQUEIDENTIFIER
DECLARE @GrossProfitTotalAccount as VARCHAR(10), @NetProfitTotalAccount as VARCHAR(10), @OverHeadTotalAccount as VARCHAR(10), @BSHStartAccount VARCHAR(10)
DECLARE @PLAppropriationAccount as VARCHAR(10), @RollUpLevel as int
DECLARE @FirstRollUpLevelPosition as int, @SecondRollUpLevelPosition as int, @ThirdRollUpLevelPosition as int, @TempStr as VARCHAR(20)
DECLARE @TransactionCategoryForQuery varchar(100) = ''

DECLARE @IncludeCurrentPeriod as bit = 1
DECLARE @IncludePeriodLastYear as bit = 1
DECLARE @IncludeYearToPeriod as bit = 1
DECLARE @IncludeTotalLastYear as bit = 1
DECLARE @IncludeLastYearToPeriod as bit = 1

IF @TransactionCategory IS NOT NULL  
	SET @TransactionCategoryForQuery = @TransactionCategory  

SELECT * INTO #PRESENTATIONCATEGORIES FROM dbo.SplitStringToTable(@TransactionCategoryForQuery, DEFAULT)

SET NOCOUNT ON 
--------------------------------------------------------------------------------------------
-- Init Variables
--------------------------------------------------------------------------------------------
SELECT @GrossProfitTotalAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader
	WHERE AG_PK = (SELECT CONVERT(UNIQUEIDENTIFIER, CONVERT(NVARCHAR(4000), CONVERT(VARBINARY(8000), SD_BinaryValue)))
	FROM dbo.stmdata WHERE sd_name = 'GL_GROSS_PROFIT_TOTAL_ACCOUNT'))

SELECT @NetProfitTotalAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader
	WHERE AG_PK = (SELECT CONVERT(UNIQUEIDENTIFIER, CONVERT(NVARCHAR(4000), CONVERT(VARBINARY(8000), SD_BinaryValue)))
	FROM dbo.stmdata WHERE sd_name = 'GL_NET_PROFIT_TOTAL_ACCOUNT'))

SELECT @OverHeadTotalAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader
	WHERE AG_PK = (SELECT CONVERT(UNIQUEIDENTIFIER, CONVERT(NVARCHAR(4000), CONVERT(VARBINARY(8000), SD_BinaryValue)))
	FROM dbo.stmdata WHERE sd_name = 'GL_OVERHEAD_TOTAL_ACCOUNT'))

SELECT @PLAppropriationAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader
	WHERE AG_PK = (SELECT CONVERT(UNIQUEIDENTIFIER, CONVERT(NVARCHAR(4000), CONVERT(VARBINARY(8000), SD_BinaryValue)))
	FROM dbo.stmdata WHERE sd_name = 'GL_PL_APPROPRIATION_ACCOUNT'))

SELECT @BSHStartAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader
	WHERE AG_PK = (SELECT CONVERT(UNIQUEIDENTIFIER, CONVERT(NVARCHAR(4000), CONVERT(VARBINARY(8000), SD_BinaryValue)))
	FROM dbo.stmdata WHERE sd_name = 'GL_BS_ACCOUNT_START'))

SELECT @PeriodYear = CAST(LEFT(CAST(@Period AS CHAR(6)), 4) AS INT)
SELECT @PeriodLastYear = @Period - 100

SELECT @LastYear = @PeriodYear - 1
SELECT TOP 1 @PeriodCurrentYearBegin = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear AND AM_GC_Company = @CompanyPK ORDER BY AM_Period
SELECT TOP 1 @PeriodYearEnd = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @PeriodYear AND AM_GC_Company = @CompanyPK ORDER BY AM_Period DESC
SELECT TOP 1 @PeriodLastYearBegin = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @LastYear AND AM_GC_Company = @CompanyPK ORDER BY AM_Period
SELECT TOP 1 @PeriodLastYearEnd = AM_Period FROM dbo.AccPeriodManagement WHERE AM_Year = @LastYear AND AM_GC_Company = @CompanyPK ORDER BY AM_Period DESC

SET @PLAppropriationAccount = ISNULL(@PLAppropriationAccount, '')

IF NULLIF(@OnlyCalculationsForPeriodAnalysis, '') IS NOT NULL
BEGIN
	SET @IncludeCurrentPeriod 
		= (SELECT CASE WHEN CHARINDEX(':CurrentPeriod:',    @OnlyCalculationsForPeriodAnalysis) > 0 THEN 1 ELSE 0 END);
	SET @IncludePeriodLastYear 
		= (SELECT CASE WHEN CHARINDEX(':PeriodLastYear:',   @OnlyCalculationsForPeriodAnalysis) > 0 THEN 1 ELSE 0 END);
	SET @IncludeYearToPeriod 
		= (SELECT CASE WHEN CHARINDEX(':YearToPeriod:',     @OnlyCalculationsForPeriodAnalysis) > 0 THEN 1 ELSE 0 END);
	SET @IncludeLastYearToPeriod
		= (SELECT CASE WHEN CHARINDEX(':LastYearToPeriod:', @OnlyCalculationsForPeriodAnalysis) > 0 THEN 1 ELSE 0 END);
	SET @IncludeTotalLastYear
		= (SELECT CASE WHEN CHARINDEX(':TotalLastYear:',    @OnlyCalculationsForPeriodAnalysis) > 0 THEN 1 ELSE 0 END);
END

--------------------------------------------------------------------------------------------
-- Temp Tables
--------------------------------------------------------------------------------------------

CREATE TABLE #PL
(
	AccountPK UNIQUEIDENTIFIER,
	AccountNumber NVARCHAR(40) COLLATE database_default,
	AccountNumberForTotals NVARCHAR(40) COLLATE database_default,
	AccountNumberForSequence NVARCHAR(40) COLLATE database_default,
	PrintSequence INT,
	AccountName NVARCHAR(160) COLLATE database_default,
	AccountType CHAR(3) COLLATE database_default,
	Units VARCHAR(3) COLLATE database_default,
	HeaderDependsOnTotal UNIQUEIDENTIFIER,
	SectionType CHAR(2) COLLATE database_default,
	DebitCredit CHAR(2) COLLATE database_default,
	CurrentPeriodStandard DECIMAL(28,4),
	CurrentPeriodPresentationJournals DECIMAL(28,4),
	CurrentPeriod DECIMAL(28,4),
	YearToPeriodStandard DECIMAL(28,4),
	YearToPeriodPresentationJournals DECIMAL(28,4),
	YearToPeriod DECIMAL(28,4),
	PeriodLastYearStandard DECIMAL(28,4),
	PeriodLastYearPresentationJournals DECIMAL(28,4),
	PeriodLastYear DECIMAL(28,4),
	LastYearToPeriodStandard DECIMAL(28,4),
	LastYearToPeriodPresentationJournals DECIMAL(28,4),
	LastYearToPeriod DECIMAL(28,4),
	TotalLastYearStandard DECIMAL(28,4),
	TotalLastYearPresentationJournals DECIMAL(28,4),
	TotalLastYear DECIMAL(28,4),
	BudgetCurrentPeriod DECIMAL(28,4),
	BudgetYearToPeriod DECIMAL(28,4),
	BudgetLastYearTotal DECIMAL(28,4),
	TotalYearBudget DECIMAL(28,4),
	TTL INT,
	PercentageAccount VARCHAR(10) COLLATE database_default,
	ConsolidateAccount VARCHAR(10) COLLATE database_default,
	AlternateAccount VARCHAR(10) COLLATE database_default,
	BranchPK UNIQUEIDENTIFIER,
	BranchCode CHAR(3) COLLATE database_default,
	BranchName NVARCHAR(50) COLLATE database_default,
	DepartmentPK UNIQUEIDENTIFIER,
	DepartmentCode CHAR(3) COLLATE database_default,
	DepartmentName VARCHAR(35) COLLATE database_default,
	PercentageAccountPK UNIQUEIDENTIFIER,
	ConsolidateAccountPK UNIQUEIDENTIFIER,
	AlternateAccountPK UNIQUEIDENTIFIER,
	CurrentDebit DECIMAL(28,4),
	CurrentDebitForCalculateTotal DECIMAL(28,4),
	CurrentCredit DECIMAL(28,4),
	CurrentCreditForCalculateTotal DECIMAL(28,4),
	CurrentStandard DECIMAL(28,4),
	CurrentStandardForCalculateTotal DECIMAL(28,4),
	CurrentPresentationJournals DECIMAL(28,4),
	CurrentPresentationJournalsForCalculateTotal DECIMAL(28,4),
	ClosingDebit DECIMAL(28,4),
	ClosingDebitForCalculateTotal DECIMAL(28,4),
	ClosingCredit DECIMAL(28,4),
	ClosingCreditForCalculateTotal DECIMAL(28,4),
	ClosingStandard DECIMAL(28,4),
	ClosingStandardForCalculateTotal DECIMAL(28,4),
	ClosingPresentationJournals DECIMAL(28,4),
	ClosingPresentationJournalsForCalculateTotal DECIMAL(28,4),
	CurrentYearMovement DECIMAL(28,4),
	GLAccountNum VARCHAR(10) COLLATE database_default,
	AccountNumGroupHeader VARCHAR(10) COLLATE database_default,
	CanRollUp CHAR(1) COLLATE database_default,
	BranchMgtCode VARCHAR(3) COLLATE database_default,
	IsGroupedByMgtCode INT DEFAULT(0),
	-----------------------------------------------------------------------
	-- #PLSINGLEPERIOD in ProfitAndLossReportPeriodAnalysis must have same column as #PL
	-----------------------------------------------------------------------
)

CREATE INDEX AccountPKAndBranchPKAndDepartmentPK ON #PL (AccountPK, BranchPK, DepartmentPK, AccountNumber, GLAccountNum, AccountType, SectionType)

CREATE TABLE #PLConsol
(
	AccountNumber NVARCHAR(40) COLLATE database_default,
	AccountName NVARCHAR(160) COLLATE database_default,
	AccountType CHAR(3) COLLATE database_default,
	Units VARCHAR(3) COLLATE database_default,
	SectionType CHAR(2) COLLATE database_default,
	LastYearToPeriodStandard DECIMAL(28,4),
	LastYearToPeriodPresentationJournals DECIMAL(28,4),
	LastYearToPeriod DECIMAL(28,4),
	LastYearToPeriodCredit DECIMAL(28,4),
	LastYearToPeriodDebit DECIMAL(28,4),
	TotalLastYearStandard DECIMAL(28,4),
	TotalLastYearPresentationJournals DECIMAL(28,4),
	TotalLastYear DECIMAL(28,4),
	CurrentPeriodStandard DECIMAL(28,4),
	CurrentPeriodPresentationJournals DECIMAL(28,4),
	CurrentPeriod DECIMAL(28,4),
	CurrentDebit DECIMAL(28,4),
	CurrentDebitForCalculateTotal DECIMAL(28,4),
	CurrentCredit DECIMAL(28,4),
	CurrentCreditForCalculateTotal DECIMAL(28,4),
	CurrentStandard DECIMAL(28,4),
	CurrentStandardForCalculateTotal DECIMAL(28,4),
	CurrentPresentationJournals DECIMAL(28,4),
	CurrentPresentationJournalsForCalculateTotal DECIMAL(28,4),
	CurrentYearMovement DECIMAL(28,4),
	CurrentYearMovementCredit DECIMAL(28,4),
	CurrentYearMovementDebit DECIMAL(28,4),
	YearToPeriodStandard DECIMAL(28,4),
	YearToPeriodPresentationJournals DECIMAL(28,4),
	YearToPeriod DECIMAL(28,4),
	ClosingDebit DECIMAL(28,4),
	ClosingDebitForCalculateTotal DECIMAL(28,4),
	ClosingCredit DECIMAL(28,4),
	ClosingCreditForCalculateTotal DECIMAL(28,4),
	ClosingStandard DECIMAL(28,4),
	ClosingStandardForCalculateTotal DECIMAL(28,4),
	ClosingPresentationJournals DECIMAL(28,4),
	ClosingPresentationJournalsForCalculateTotal DECIMAL(28,4),
	PeriodLastYearStandard DECIMAL(28,4),
	PeriodLastYearPresentationJournals DECIMAL(28,4),
	PeriodLastYear DECIMAL(28,4),
	GLAccountNum VARCHAR(10) COLLATE database_default,
	BudgetCurrentPeriod DECIMAL(28,4),
	BudgetYearToPeriod DECIMAL(28,4),
	TotalYearBudget DECIMAL(28,4),
	AccountNumberForSequence NVARCHAR(40) COLLATE database_default,
	PrintSequence INT,
	DebitCredit CHAR(2) COLLATE database_default

	-----------------------------------------------------------------------
	-- #PLConsol in ProfitAndLossReportPeriodAnalysis must have the same columns as this #PLConsol
	-----------------------------------------------------------------------
)

DECLARE @MatchedBranchFound as char(1) = 'Y'
If(@BranchManagementCode IS NOT NULL AND @BranchManagementCode <> '')
BEGIN
	DECLARE @BranchsForSelectedManagementCode as VARCHAR(8000)
	SELECT @BranchsForSelectedManagementCode = COALESCE(@BranchsForSelectedManagementCode + ',', '') + GB_Code FROM dbo.GlbBranch
	WHERE  GB_AccountingGroupCode = @BranchManagementCode AND (CHARINDEX(GB_Code, ISNULL(@BranchList,'')) > 0 OR ISNULL(@BranchList,'') = '') AND GB_GC = @CompanyPK

	IF(@BranchsForSelectedManagementCode IS NULL OR @BranchsForSelectedManagementCode = '') SET @MatchedBranchFound = 'N'
	SET @BranchList = @BranchsForSelectedManagementCode
END


--------------------------------------------------------------------------------------------  
-- UPDATE #BRANCH, #DEPARTMENT  
--------------------------------------------------------------------------------------------  

SELECT GB_PK AS GBPK, GB_Code AS GBCode, GB_BranchName AS GBName, GB_AccountingGroupCode AS GBAccGroupCode 
INTO #BRANCH 
FROM dbo.GlbBranch 
WHERE (charindex(GB_Code, isnull(@BranchList,'')) > 0 OR isnull(@BranchList,'') = '') AND GB_GC = @CompanyPK 

SELECT GE_PK AS GEPK, GE_Code AS GECode, GE_Desc AS GEName 
INTO #DEPARTMENT 
FROM dbo.GlbDepartment 
WHERE (charindex(GE_Code, isnull(@DepartmentList,'')) > 0 OR isnull(@DepartmentList,'') = '') 


IF @MatchedBranchFound = 'Y'
BEGIN
	--------------------------------------------------------------------------------------------
	-- ADD GL Accounts to #PL
	--------------------------------------------------------------------------------------------
	IF @ReportType = 'PNL'
		BEGIN
		  IF @TSGroupBy = ''
			  BEGIN
				INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
					PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK)
					SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
					AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum
					FROM dbo.AccGLHeader
					WHERE AG_AccountType NOT IN ('ALT') AND AG_Column IN ('OV', 'AP', 'TS')
					ORDER BY AG_AccountNum
			  END
		  ELSE IF @TSGroupBy = 'Branch'
				BEGIN
					INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
						PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK, BranchPK, BranchCode, BranchName)
					(
						SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
							AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum,
							GBPK, GBCode, GBName
						FROM dbo.AccGLHeader glHeader
							INNER JOIN (
								SELECT AA_AG HeaderPk, GBPK, GBCode, GBName
									FROM dbo.AccGLAggregate
									INNER JOIN #Branch ON GBPK = AA_GB 
									INNER JOIN #Department ON GEPK = AA_GE 
									WHERE AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
								UNION
								SELECT AU_AG HeaderPk, GBPK, GBCode, GBName
									FROM dbo.AccGLBudget
									INNER JOIN #Branch ON GBPK = AU_GB 
									INNER JOIN #Department ON GEPK = AU_GE 
									WHERE @IncludeBudget = 'Y'
							) GLBranch ON GLBranch.HeaderPk = glHeader.AG_PK
						WHERE
							(AG_Column = 'TS' OR (@SplitDebitCredit = 'N' AND AG_Column IN ('OV', 'AP'))) AND AG_AccountType != 'ALT'

						UNION ALL

						SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
							AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum,
							NULL, NULL, NULL
						FROM dbo.AccGLHeader
						WHERE @SplitDebitCredit = 'N' AND AG_AccountType IN ('TTL', 'CLN', 'HDR')
					) ORDER BY AG_AccountNum
				END
		  ELSE IF @TSGroupBy = 'Department'
				BEGIN
					INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
						PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK, DepartmentPK, DepartmentCode, DepartmentName)
					(
						SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
							AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum,
							GEPK, GECode, GEName
						FROM dbo.AccGLHeader glHeader
						INNER JOIN (
							SELECT AA_AG HeaderPK, GEPK, GECode, GEName, 1 as IsFromAccGLHeader
								FROM dbo.AccGLAggregate 
									INNER JOIN #Branch ON GBPK = AA_GB 
									INNER JOIN #Department ON GEPK = AA_GE 
								WHERE AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
							UNION					
							SELECT AU_AG HeaderPk, GEPK, GECode, GEName, 0 as IsFromAccGLHeader
								FROM dbo.AccGLBudget 
									INNER JOIN #Branch ON GBPK = AU_GB 
									INNER JOIN #Department ON GEPK = AU_GE 
									WHERE @IncludeBudget = 'Y'
							) GLDepartment ON GLDepartment.HeaderPK = glHeader.AG_PK
						WHERE 
						(AG_Column = 'TS' OR (IsFromAccGLHeader=1 AND @SplitDebitCredit = 'N' AND AG_Column IN ('OV', 'AP'))) AND AG_AccountType != 'ALT'

						UNION

						SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
							AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum,
							NULL, NULL, NULL
						FROM dbo.AccGLHeader
						WHERE @SplitDebitCredit = 'N' AND AG_AccountType IN ('TTL', 'CLN', 'HDR')
					) ORDER BY AG_AccountNum
				END
		  ELSE IF @TSGroupBy = 'Mgt'
				BEGIN
					INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
						PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK, BranchPK, BranchCode, BranchName, BranchMgtCode, IsGroupedByMgtCode)
					(
						SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
							AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum,
							GBPK, GBCode, GBName, GBAccGroupCode, IsGroupedByMgtCode
						FROM dbo.AccGLHeader glHeader
							INNER JOIN (
								SELECT AA_AG HeaderPk, GBPK, GBCode, GBName, 
									CASE GBAccGroupCode WHEN '' THEN GBCode ELSE GBAccGroupCode END AS GBAccGroupCode,
									CASE GBAccGroupCode WHEN '' THEN 0 ELSE 1 END AS IsGroupedByMgtCode
									FROM dbo.AccGLAggregate
									INNER JOIN #Branch ON GBPK = AA_GB 
									INNER JOIN #Department ON GEPK = AA_GE 
									WHERE AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
								UNION
								SELECT AU_AG HeaderPk, GBPK, GBCode, GBName, 
									CASE GBAccGroupCode WHEN '' THEN GBCode ELSE GBAccGroupCode END AS GBAccGroupCode,
									CASE GBAccGroupCode WHEN '' THEN 0 ELSE 1 END AS IsGroupedByMgtCode
									FROM dbo.AccGLBudget
									INNER JOIN #Branch ON GBPK = AU_GB 
									INNER JOIN #Department ON GEPK = AU_GE 
									WHERE @IncludeBudget = 'Y'
							) GLBranch ON GLBranch.HeaderPk = glHeader.AG_PK
						WHERE
							(AG_Column = 'TS' OR (@SplitDebitCredit = 'N' AND AG_Column IN ('OV', 'AP'))) AND AG_AccountType != 'ALT'

						UNION ALL

						SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
							AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum,
							NULL, NULL, NULL,NULL,0
						FROM dbo.AccGLHeader
						WHERE @SplitDebitCredit = 'N' AND AG_AccountType IN ('TTL', 'CLN', 'HDR')
					) ORDER BY AG_AccountNum
				END
		END
	ELSE IF @ReportType = 'BSH'
	  BEGIN
		INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
			PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK)
			SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
			AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum
			FROM dbo.AccGLHeader
			ORDER BY AG_AccountNum
	  END
	ELSE IF @ReportType = 'TBS'
	  BEGIN
		IF @Language = 'ZH-CN'
		  BEGIN
			DECLARE @NumberFormat VARCHAR(30), @NumberFormatLen INT, @CountryCode CHAR(2)
			SET @CountryCode = 'CN'
			SELECT TOP 1 @NumberFormat = NumberFormat, @NumberFormatLen = CAST(LEFT(NumberFormat,1) AS INT) 
			FROM dbo.AccMultilingualGLAccountFormats()
			WHERE Language = @Language AND Country = @CountryCode
		 
			DECLARE	@StrFormat NVARCHAR(30)	
			SELECT @StrFormat = [Value] FROM dbo.AccGLAccountRegistryStrFormat(@NumberFormat, @NumberFormatLen)
			
			INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
				PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK, GLAccountNum, AccountNumGroupHeader)
				SELECT YJ_AG, AJ_LocalAccountNumber, AJ_AccountDescription, AJ_ReportCategory, AccGLHeader.AG_StatisticalUnits, AJ_AJ_HeaderDependsOnTotal , AG_Column, AG_PrintSequence, AJ_DebitCredit, AJ_TotalLevel,
				AJ_AJ_PercentNum, AJ_AJ_ConsolidationNum, AJ_AJ_AlternativeNum, AG_AccountNum, LEFT(AJ_LocalAccountNumber, @NumberFormatLen) + @StrFormat
				FROM dbo.AccGLAccountDescriptor
				INNER JOIN dbo.AccGLDescriptorPivot ON YJ_AJ = AJ_PK 
				INNER JOIN dbo.AccGLHeader ON YJ_AG = AG_PK
				WHERE AJ_ReportCategory NOT IN ('TTL', 'CLN', 'HDR') AND AJ_Language = @Language AND (AJ_RN_NKCountryOfCompliance = @CountryCode OR @CountryCode ='') AND AJ_ReportType = 'COA'
				ORDER BY AJ_LocalAccountNumber
			 
			--UPDATE AccountName
			UPDATE #PL SET AccountName = (SELECT AJ_AccountDescription FROM dbo.AccGLAccountDescriptor 
				WHERE AJ_LocalAccountNumber = AccountNumGroupHeader AND AJ_Language = @Language AND (AJ_RN_NKCountryOfCompliance = @CountryCode OR @CountryCode ='') AND AJ_ReportType = 'COA')

		  END
		ELSE
		  BEGIN
			INSERT INTO #PL (AccountPK, AccountNumber, AccountName, AccountType, Units, HeaderDependsOnTotal, SectionType, PrintSequence, DebitCredit, TTL,
				PercentageAccountPK, ConsolidateAccountPK, AlternateAccountPK)
				SELECT AG_PK, AG_AccountNum, AG_Description, AG_AccountType, AG_StatisticalUnits, AG_AG_HeaderDependsOnTotal, AG_Column, AG_PrintSequence, AG_DebitCredit, AG_TotalLevel,
				AG_AG_PercentNum, AG_AG_ConsolidationNum, AG_AG_AlternateNum
				FROM dbo.AccGLHeader
				WHERE AG_AccountType NOT IN ('TTL', 'CLN', 'HDR')
				ORDER BY AG_AccountNum
		  END
	  END

	UPDATE #PL SET AccountNumberForTotals = 
		(
			SELECT
				CASE 
					WHEN AG_Column = 'TS' THEN '1'
					WHEN AG_Column = 'OV' THEN '2'
					WHEN AG_Column = 'AP' THEN '3'
					WHEN AG_Column = 'OE' THEN '4'
					WHEN AG_Column = 'AS' THEN '5'
					WHEN AG_Column = 'LI' THEN '6'
					ELSE '0'
				END + AG_AccountNum
			FROM dbo.AccGLHeader
			WHERE AG_PK = #PL.AccountPK)

	UPDATE #PL SET AccountNumberForSequence = REPLICATE('0' , 3 - LEN(#PL.PrintSequence )) + CAST(#PL.PrintSequence AS NVARCHAR(3)) + #PL.AccountNumber

	--------------------------------------------------------------------------------------------
	-- UPDATE #PL PercentageAccount, ConsolidateAccount, AlternateAccount
	--------------------------------------------------------------------------------------------
	IF @Language = 'ZH-CN'
	BEGIN
		UPDATE #PL SET PercentageAccount = (SELECT AJ_LocalAccountNumber FROM dbo.AccGLAccountDescriptor WHERE AJ_PK = #PL.PercentageAccountPK)
		UPDATE #PL SET ConsolidateAccount = (SELECT AJ_LocalAccountNumber FROM dbo.AccGLAccountDescriptor WHERE AJ_PK = #PL.ConsolidateAccountPK)
		UPDATE #PL SET AlternateAccount = (SELECT AJ_LocalAccountNumber FROM dbo.AccGLAccountDescriptor WHERE AJ_PK = #PL.AlternateAccountPK)
	END
	ELSE
	BEGIN
		UPDATE #PL SET PercentageAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader WHERE AG_PK = #PL.PercentageAccountPK)
		UPDATE #PL SET ConsolidateAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader WHERE AG_PK = #PL.ConsolidateAccountPK)
		UPDATE #PL SET AlternateAccount = (SELECT AG_AccountNum FROM dbo.AccGLHeader WHERE AG_PK = #PL.AlternateAccountPK)
	END

	--------------------------------------------------------------------------------------------
	-- Apply Trancy Indonesia Revenue / Cost CLN mapping
	-- Mapping source: TLI_Direction_CLN_Mapping.xlsx (By CLN TRN)
	-- Detail GL accounts are explicitly mapped to the six Revenue / Cost CLN accounts.
	-- Existing consolidation mapping is retained for all accounts not listed below.
	--------------------------------------------------------------------------------------------
	IF @ReportType = 'PNL' AND @Language <> 'ZH-CN'
	BEGIN
		CREATE TABLE #RevenueCostCLNMapping
		(
			AccountNumber NVARCHAR(40) COLLATE database_default NOT NULL PRIMARY KEY,
			ConsolidateAccount NVARCHAR(40) COLLATE database_default NOT NULL
		)

		INSERT INTO #RevenueCostCLNMapping (AccountNumber, ConsolidateAccount)
		VALUES
		('1626.10.20', '1631.00.00'),
		('1626.10.10', '1631.00.00'),
		('1625.10.20', '1631.00.00'),
		('1625.10.10', '1631.00.00'),
		('1624.10.20', '1631.00.00'),
		('1624.10.10', '1631.00.00'),
		('1623.10.20', '1631.00.00'),
		('1623.10.10', '1631.00.00'),
		('1622.10.20', '1631.00.00'),
		('1622.10.10', '1631.00.00'),
		('1618.10.20', '1631.00.00'),
		('1618.10.10', '1631.00.00'),
		('1617.10.20', '1631.00.00'),
		('1617.10.10', '1631.00.00'),
		('1616.10.20', '1631.00.00'),
		('1616.10.10', '1631.00.00'),
		('1630.20.20', '1632.00.00'),
		('1630.20.10', '1632.00.00'),
		('1629.20.20', '1632.00.00'),
		('1629.20.10', '1632.00.00'),
		('1628.20.20', '1632.00.00'),
		('1628.20.10', '1632.00.00'),
		('1627.20.20', '1632.00.00'),
		('1627.20.10', '1632.00.00'),
		('1626.20.20', '1632.00.00'),
		('1626.20.10', '1632.00.00'),
		('1625.20.20', '1632.00.00'),
		('1625.20.10', '1632.00.00'),
		('1624.20.20', '1632.00.00'),
		('1624.20.10', '1632.00.00'),
		('1623.20.20', '1632.00.00'),
		('1623.20.10', '1632.00.00'),
		('1622.20.20', '1632.00.00'),
		('1622.20.10', '1632.00.00'),
		('1621.20.20', '1632.00.00'),
		('1621.20.10', '1632.00.00'),
		('1620.20.20', '1632.00.00'),
		('1620.20.10', '1632.00.00'),
		('1619.20.20', '1632.00.00'),
		('1619.20.10', '1632.00.00'),
		('1618.20.20', '1632.00.00'),
		('1618.20.10', '1632.00.00'),
		('1617.20.20', '1632.00.00'),
		('1617.20.10', '1632.00.00'),
		('1616.20.20', '1632.00.00'),
		('1616.20.10', '1632.00.00'),
		('1644.10.20', '1648.00.00'),
		('1644.10.10', '1648.00.00'),
		('1643.10.20', '1648.00.00'),
		('1643.10.10', '1648.00.00'),
		('1642.10.20', '1648.00.00'),
		('1642.10.10', '1648.00.00'),
		('1641.10.20', '1648.00.00'),
		('1641.10.10', '1648.00.00'),
		('1640.10.20', '1648.00.00'),
		('1640.10.10', '1648.00.00'),
		('1639.10.20', '1648.00.00'),
		('1639.10.10', '1648.00.00'),
		('1636.10.20', '1648.00.00'),
		('1636.10.10', '1648.00.00'),
		('1635.10.20', '1648.00.00'),
		('1635.10.10', '1648.00.00'),
		('1634.10.20', '1648.00.00'),
		('1634.10.10', '1648.00.00'),
		('1633.10.20', '1648.00.00'),
		('1633.10.10', '1648.00.00'),
		('1648.20.20', '1649.00.00'),
		('1648.20.10', '1649.00.00'),
		('1647.20.20', '1649.00.00'),
		('1647.20.10', '1649.00.00'),
		('1646.20.20', '1649.00.00'),
		('1646.20.10', '1649.00.00'),
		('1645.20.20', '1649.00.00'),
		('1645.20.10', '1649.00.00'),
		('1644.20.20', '1649.00.00'),
		('1644.20.10', '1649.00.00'),
		('1643.20.20', '1649.00.00'),
		('1643.20.10', '1649.00.00'),
		('1642.20.20', '1649.00.00'),
		('1642.20.10', '1649.00.00'),
		('1641.20.20', '1649.00.00'),
		('1641.20.10', '1649.00.00'),
		('1640.20.20', '1649.00.00'),
		('1640.20.10', '1649.00.00'),
		('1639.20.20', '1649.00.00'),
		('1639.20.10', '1649.00.00'),
		('1638.20.20', '1649.00.00'),
		('1638.20.10', '1649.00.00'),
		('1637.20.20', '1649.00.00'),
		('1637.20.10', '1649.00.00'),
		('1636.20.20', '1649.00.00'),
		('1636.20.10', '1649.00.00'),
		('1635.20.20', '1649.00.00'),
		('1635.20.10', '1649.00.00'),
		('1634.20.20', '1649.00.00'),
		('1634.20.10', '1649.00.00'),
		('1633.20.20', '1649.00.00'),
		('1633.20.10', '1649.00.00'),
		('1660.10.20', '1664.00.00'),
		('1660.10.10', '1664.00.00'),
		('1659.10.20', '1664.00.00'),
		('1659.10.10', '1664.00.00'),
		('1658.10.20', '1664.00.00'),
		('1658.10.10', '1664.00.00'),
		('1657.10.20', '1664.00.00'),
		('1657.10.10', '1664.00.00'),
		('1656.10.20', '1664.00.00'),
		('1656.10.10', '1664.00.00'),
		('1655.10.20', '1664.00.00'),
		('1655.10.10', '1664.00.00'),
		('1654.10.20', '1664.00.00'),
		('1654.10.10', '1664.00.00'),
		('1653.10.20', '1664.00.00'),
		('1653.10.10', '1664.00.00'),
		('1652.10.20', '1664.00.00'),
		('1652.10.10', '1664.00.00'),
		('1651.10.20', '1664.00.00'),
		('1651.10.10', '1664.00.00'),
		('1650.10.20', '1664.00.00'),
		('1650.10.10', '1664.00.00'),
		('1663.20.20', '1665.00.00'),
		('1663.20.10', '1665.00.00'),
		('1662.20.20', '1665.00.00'),
		('1662.20.10', '1665.00.00'),
		('1661.20.20', '1665.00.00'),
		('1661.20.10', '1665.00.00'),
		('1660.20.20', '1665.00.00'),
		('1660.20.10', '1665.00.00'),
		('1659.20.20', '1665.00.00'),
		('1659.20.10', '1665.00.00'),
		('1658.20.20', '1665.00.00'),
		('1658.20.10', '1665.00.00'),
		('1657.20.20', '1665.00.00'),
		('1657.20.10', '1665.00.00'),
		('1656.20.20', '1665.00.00'),
		('1656.20.10', '1665.00.00'),
		('1655.20.20', '1665.00.00'),
		('1655.20.10', '1665.00.00'),
		('1654.20.20', '1665.00.00'),
		('1654.20.10', '1665.00.00'),
		('1653.20.20', '1665.00.00'),
		('1653.20.10', '1665.00.00'),
		('1652.20.20', '1665.00.00'),
		('1652.20.10', '1665.00.00'),
		('1651.20.20', '1665.00.00'),
		('1651.20.10', '1665.00.00'),
		('1650.20.20', '1665.00.00'),
		('1650.20.10', '1665.00.00'),
		('1666.20.10', '1665.00.00'),
		('1667.20.10', '1665.00.00')

		UPDATE PL
		SET PL.ConsolidateAccount = M.ConsolidateAccount
		FROM #PL PL
		INNER JOIN #RevenueCostCLNMapping M
			ON M.AccountNumber = PL.AccountNumber
		WHERE PL.AccountType = 'P&L'

		--------------------------------------------------------------------------------------------
		-- Group Trancy Revenue / Cost detail accounts by their mapped CLN category.
		-- Keep mapped detail accounts first, followed by the corresponding CLN total row.
		-- The group block starts at the earliest existing PrintSequence among these accounts,
		-- while all unrelated accounts retain their original sequence.
		--------------------------------------------------------------------------------------------
		DECLARE @RevenueCostGroupPrintSequence INT

		SELECT @RevenueCostGroupPrintSequence = MIN(PrintSequence)
		FROM #PL
		WHERE AccountNumber IN
		(
			'1631.00.00', '1632.00.00', '1648.00.00',
			'1649.00.00', '1664.00.00', '1665.00.00'
		)
		OR ConsolidateAccount IN
		(
			'1631.00.00', '1632.00.00', '1648.00.00',
			'1649.00.00', '1664.00.00', '1665.00.00'
		)
		OR AccountNumber IN
		(
			'1010.10.10',
			'1010.10.20',
			'1020.10.10',
			'1020.10.20',
			'1030.10.10',
			'1030.10.20',
			'1040.10.10',
			'1040.10.20',
			'1050.10.10',
			'1050.10.20',
			'1060.10.10',
			'1060.10.20',
			'1070.10.10',
			'1070.10.20',
			'1080.10.10',
			'1080.10.20',
			'1090.10.10',
			'1090.10.20',
			'1110.10.10',
			'1110.10.20',
			'1010.20.10',
			'1010.20.20',
			'1030.20.10',
			'1030.20.20',
			'1040.20.10',
			'1040.20.20',
			'1050.20.10',
			'1050.20.20',
			'1060.20.10',
			'1060.20.20',
			'1070.20.10',
			'1070.20.20',
			'1080.20.10',
			'1080.20.20',
			'1090.20.10',
			'1090.20.20',
			'1110.20.10',
			'1110.20.20',
			'1320.20.00'
		)

		-- Place PROFIT AND LOSS ACCOUNT above the 39 custom Revenue / Cost accounts.
		UPDATE PL
		SET AccountNumberForSequence =
			REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
			+ CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
			+ '00000' + PL.AccountNumber
		FROM #PL PL
		WHERE UPPER(LTRIM(RTRIM(PL.AccountName))) = 'PROFIT AND LOSS ACCOUNT'

		-- Place the additional Revenue / Cost GL accounts before Revenue EXP.
		-- The explicit rank preserves the exact order supplied for Trancy Indonesia.
		UPDATE PL
		SET AccountNumberForSequence =
			REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
			+ CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
			+ '00'
			+ RIGHT('000' + CAST(TopAccounts.DisplaySequence AS VARCHAR(3)), 3)
			+ PL.AccountNumber
		FROM #PL PL
		INNER JOIN (
			VALUES
			('1010.10.10', 1),
			('1010.10.20', 2),
			('1020.10.10', 3),
			('1020.10.20', 4),
			('1030.10.10', 5),
			('1030.10.20', 6),
			('1040.10.10', 7),
			('1040.10.20', 8),
			('1050.10.10', 9),
			('1050.10.20', 10),
			('1060.10.10', 11),
			('1060.10.20', 12),
			('1070.10.10', 13),
			('1070.10.20', 14),
			('1080.10.10', 15),
			('1080.10.20', 16),
			('1090.10.10', 17),
			('1090.10.20', 18),
			('1110.10.10', 19),
			('1110.10.20', 20),
			('1010.20.10', 21),
			('1010.20.20', 22),
			('1030.20.10', 23),
			('1030.20.20', 24),
			('1040.20.10', 25),
			('1040.20.20', 26),
			('1050.20.10', 27),
			('1050.20.20', 28),
			('1060.20.10', 29),
			('1060.20.20', 30),
			('1070.20.10', 31),
			('1070.20.20', 32),
			('1080.20.10', 33),
			('1080.20.20', 34),
			('1090.20.10', 35),
			('1090.20.20', 36),
			('1110.20.10', 37),
			('1110.20.20', 38),
			('1320.20.00', 39)
		) AS TopAccounts(AccountNumber, DisplaySequence)
			ON TopAccounts.AccountNumber = PL.AccountNumber
		WHERE PL.AccountType = 'P&L'

		UPDATE PL
		SET AccountNumberForSequence =
			REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
			+ CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
			+ CASE PL.AccountNumber
				WHEN '1631.00.00' THEN '01'
				WHEN '1632.00.00' THEN '02'
				WHEN '1648.00.00' THEN '03'
				WHEN '1649.00.00' THEN '04'
				WHEN '1664.00.00' THEN '05'
				WHEN '1665.00.00' THEN '06'
			END
			+ '1' + PL.AccountNumber
		FROM #PL PL
		WHERE PL.AccountType = 'CLN'
		AND PL.AccountNumber IN
		(
			'1631.00.00', '1632.00.00', '1648.00.00',
			'1649.00.00', '1664.00.00', '1665.00.00'
		)

		UPDATE PL
		SET AccountNumberForSequence =
			REPLICATE('0', 3 - LEN(@RevenueCostGroupPrintSequence))
			+ CAST(@RevenueCostGroupPrintSequence AS NVARCHAR(3))
			+ CASE PL.ConsolidateAccount
				WHEN '1631.00.00' THEN '01'
				WHEN '1632.00.00' THEN '02'
				WHEN '1648.00.00' THEN '03'
				WHEN '1649.00.00' THEN '04'
				WHEN '1664.00.00' THEN '05'
				WHEN '1665.00.00' THEN '06'
			END
			+ '0' + PL.AccountNumber
		FROM #PL PL
		WHERE PL.AccountType = 'P&L'
		AND PL.ConsolidateAccount IN
		(
			'1631.00.00', '1632.00.00', '1648.00.00',
			'1649.00.00', '1664.00.00', '1665.00.00'
		)

	END
	--------------------------------------------------------------------------------------------
	-- UPDATE #PL with CurrentPeriod
	--------------------------------------------------------------------------------------------
	IF @IncludeCurrentPeriod = 1
	BEGIN
		IF @TSGroupBy = ''
		BEGIN
			UPDATE #PL SET CurrentPeriodStandard = Sums.Standard, CurrentPeriodPresentationJournals = Sums.Total - Sums.Standard, CurrentPeriod = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, 
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period = @Period
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG) Sums
			WHERE Sums.AA_AG = #PL.AccountPK
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			UPDATE #PL SET CurrentPeriodStandard = Sums.Standard, CurrentPeriodPresentationJournals = Sums.Total - Sums.Standard, CurrentPeriod = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GB,  
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period = @Period
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GB) Sums
			WHERE Sums.AA_AG = #PL.AccountPK AND Sums.AA_GB = #PL.BranchPK
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			UPDATE #PL SET CurrentPeriodStandard = Sums.Standard, CurrentPeriodPresentationJournals = Sums.Total - Sums.Standard, CurrentPeriod = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GE,  
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period = @Period
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GE) Sums
			WHERE Sums.AA_AG = #PL.AccountPK AND Sums.AA_GE = #PL.DepartmentPK
		END
	END -- @IncludeCurrentPeriod = 1
	--------------------------------------------------------------------------------------------
	-- UPDATE #PL with YearToPeriod and TotalLastYear
	--------------------------------------------------------------------------------------------
	IF @ReportType = 'PNL'
	BEGIN
		IF @TSGroupBy = ''
		BEGIN
			IF @IncludeYearToPeriod = 1 
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard, YearToPeriod = Sums.Total
				FROM ( 
					SELECT  AccGLAggregate.AA_AG, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLAggregate.AA_Period >= @PeriodCurrentYearBegin AND 
						AccGLAggregate.AA_Period <= @Period AND 
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG) Sums
				WHERE 
					(@PLAppropriationAccount = '' OR #PL.AccountNumber <> @PLAppropriationAccount) AND Sums.AA_AG = #PL.AccountPK 
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1
			BEGIN
				UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total
				FROM ( 
					SELECT  AccGLAggregate.AA_AG, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND 
						AccGLAggregate.AA_Period <= @PeriodLastYearEnd AND 
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG) Sums
				WHERE 
					(@PLAppropriationAccount = '' OR #PL.AccountNumber <> @PLAppropriationAccount) AND Sums.AA_AG = #PL.AccountPK 
			END -- @IncludeTotalLastYear = 1
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard, YearToPeriod = Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GB, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLAggregate.AA_Period >= @PeriodCurrentYearBegin AND 
						AccGLAggregate.AA_Period <= @Period AND 
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GB) Sums
				WHERE 
					(@PLAppropriationAccount = '' OR #PL.AccountNumber <> @PLAppropriationAccount) AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1
			BEGIN
				UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GB, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND 
						AccGLAggregate.AA_Period <= @PeriodLastYearEnd AND 
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GB) Sums
				WHERE 
					(@PLAppropriationAccount = '' OR #PL.AccountNumber <> @PLAppropriationAccount) AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeTotalLastYear = 1
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard, YearToPeriod = Sums.Total 
				FROM (
					SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GE, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLAggregate.AA_Period >= @PeriodCurrentYearBegin AND 
						AccGLAggregate.AA_Period <= @Period AND 
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GE) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber <> @PLAppropriationAccount) AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1
			BEGIN
				UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total 
				FROM (
					SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GE, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND 
						AccGLAggregate.AA_Period <= @PeriodLastYearEnd AND 
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GE) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber <> @PLAppropriationAccount) AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeTotalLastYear = 1
		END
		--------------------------------------------------------------------------------------------
		--ADD Journals made to Retained Earnings Account
		--------------------------------------------------------------------------------------------
		IF @TSGroupBy = ''
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard, YearToPeriod = Sums.Total 
				FROM (
					SELECT 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount	AND	
						AA_Period <= @Period AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount)
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1
			BEGIN
				UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total 
				FROM (
					SELECT 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount	AND	
						AA_Period <= @PeriodLastYearEnd AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount)
			END -- @IncludeTotalLastYear = 1

			IF @IncludeLastYearToPeriod = 1
			BEGIN
				UPDATE #PL SET LastYearToPeriodStandard = Sums.Standard, LastYearToPeriodPresentationJournals = Sums.Total - Sums.Standard, LastYearToPeriod = Sums.Total 
				FROM (
					SELECT 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount AND
						AA_Period <= @PeriodLastYear AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount)
			END -- @IncludeLastYearToPeriod = 1
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard, YearToPeriod = Sums.Total 
				FROM (
					SELECT  AccGLAggregate.AA_GB,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount	AND	
						AA_Period <= @Period AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_GB) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount) AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1
			BEGIN
				UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total 
				FROM (
					SELECT  AccGLAggregate.AA_GB, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount	AND	
						AA_Period <= @PeriodLastYearEnd AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_GB) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount) AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeTotalLastYear = 1

			IF @IncludeLastYearToPeriod = 1
			BEGIN
				UPDATE #PL SET LastYearToPeriodStandard = Sums.Standard, LastYearToPeriodPresentationJournals = Sums.Total - Sums.Standard, LastYearToPeriod = Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_GB, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount AND
						AA_Period <= @PeriodLastYear AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_GB) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount) AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeLastYearToPeriod = 1
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard, YearToPeriod = Sums.Total  
				FROM (
					SELECT  AccGLAggregate.AA_GE,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount	AND	
						AA_Period <= @Period AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_GE) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount) AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1
			BEGIN
				UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total 
				FROM (
					SELECT  AccGLAggregate.AA_GE, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount	AND	
						AA_Period <= @PeriodLastYearEnd AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_GE) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount) AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeTotalLastYear = 1

			IF @IncludeLastYearToPeriod = 1
			BEGIN
				UPDATE #PL SET LastYearToPeriodStandard = Sums.Standard, LastYearToPeriodPresentationJournals = Sums.Total - Sums.Standard, LastYearToPeriod = Sums.Total 
				FROM (
					SELECT  AccGLAggregate.AA_GE, 
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AccGLAggregate.AA_GC = @CompanyPK AND 
						AccGLHeader.AG_AccountNum = @PLAppropriationAccount AND
						AA_Period <= @PeriodLastYear AND
						(AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_GE) Sums
				WHERE (@PLAppropriationAccount = '' OR #PL.AccountNumber = @PLAppropriationAccount) AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeLastYearToPeriod = 1
		END
	END
	ELSE IF @ReportType = 'TBS' OR @ReportType = 'BSH'
	BEGIN
		IF @IncludeYearToPeriod = 1
		BEGIN
			--UPDATE YearToPeriod FOR P&L Accounts
			UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard , YearToPeriod =Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodCurrentYearBegin AND AccGLAggregate.AA_Period <= @Period)
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG) Sums
			WHERE #PL.AccountType = 'P&L' AND Sums.AA_AG = #PL.AccountPK

			--UPDATE YearToPeriod FOR BS Accounts
			UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard , YearToPeriod =Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period <= @Period
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG) Sums
			WHERE #PL.AccountType = 'BSH' AND Sums.AA_AG = #PL.AccountPK

			--UPDATE YearToPeriod FOR NOTE Accounts
			IF @ReportType = 'TBS'
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard , YearToPeriod =Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_AG,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
						WHERE AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period <= @Period
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG) Sums
				WHERE #PL.AccountType = 'NTE' AND Sums.AA_AG = #PL.AccountPK AND #PL.AccountNumber >= @BSHStartAccount

				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard , YearToPeriod =Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_AG,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
						WHERE AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodCurrentYearBegin AND AccGLAggregate.AA_Period <= @Period)
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG) Sums
				WHERE #PL.AccountType = 'NTE' AND Sums.AA_AG = #PL.AccountPK AND #PL.AccountNumber < @BSHStartAccount
			END
			ELSE -- @ReportType = 'TBS'
			BEGIN
				UPDATE #PL SET YearToPeriodStandard = Sums.Standard, YearToPeriodPresentationJournals = Sums.Total - Sums.Standard , YearToPeriod =Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_AG,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
						WHERE AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period <= @Period
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
					GROUP BY AccGLAggregate.AA_AG) Sums
				WHERE #PL.AccountType = 'NTE' AND Sums.AA_AG = #PL.AccountPK 
			END -- @ReportType = 'TBS'
		END -- @IncludeYearToPeriod = 1
	END

	--------------------------------------------------------------------------------------------
	--Calculate/UPDATE Retained Earnings YTD
	--------------------------------------------------------------------------------------------
	IF @PLAppropriationAccount <> ''
	BEGIN
		Declare @TotalLastYearStandard DECIMAL(28,4)
		Declare @TotalLastYearPresentationJournals DECIMAL(28,4)
		Declare @TotalLastYear DECIMAL(28,4)
	
		IF @TSGroupBy = ''
		BEGIN
			IF @IncludeTotalLastYear = 1
			BEGIN
				SET @TotalLastYearStandard = 
					(
						SELECT 
							SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)))
						FROM 
							dbo.AccGLAggregate
							INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
							INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
							INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
						WHERE AG_AccountType = 'P&L'
							AND AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodLastYearBegin
							AND AccGLAggregate.AA_TransactionCategory = '' 
					)

				SET @TotalLastYearPresentationJournals = 
					(
						SELECT 
							SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)))
						FROM 
							dbo.AccGLAggregate
							INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
							INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
							INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
						WHERE AG_AccountType = 'P&L'
							AND AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodLastYearBegin
							AND AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) AND AccGLAggregate.AA_TransactionCategory <> ''
					)

				SET @TotalLastYear = ISNULL(@TotalLastYearStandard, 0) + ISNULL(@TotalLastYearPresentationJournals, 0)
			END -- @IncludeTotalLastYear = 1

			IF @IncludeYearToPeriod = 1 OR @IncludeTotalLastYear = 1 OR @IncludeLastYearToPeriod = 1
			BEGIN
				UPDATE 
					#PL 
				SET YearToPeriodStandard                 = ISNULL(YearToPeriodStandard, 0)                 + CASE WHEN @IncludeYearToPeriod     = 1 THEN ISNULL(Sums.Standard, 0)                         ELSE 0 END,
					TotalLastYearStandard                = ISNULL(TotalLastYearStandard, 0)                + CASE WHEN @IncludeTotalLastYear    = 1 THEN ISNULL(@TotalLastYearStandard, 0)                ELSE 0 END,
					LastYearToPeriodStandard             = ISNULL(LastYearToPeriodStandard, 0)             + CASE WHEN @IncludeLastYearToPeriod = 1 THEN ISNULL(@TotalLastYearStandard, 0)                ELSE 0 END,
					YearToPeriodPresentationJournals     = ISNULL(YearToPeriodPresentationJournals, 0)     + CASE WHEN @IncludeYearToPeriod     = 1 THEN ISNULL(Sums.Total, 0) - ISNULL(Sums.Standard, 0) ELSE 0 END,
					TotalLastYearPresentationJournals    = ISNULL(TotalLastYearPresentationJournals, 0)    + CASE WHEN @IncludeTotalLastYear    = 1 THEN ISNULL(@TotalLastYearPresentationJournals, 0)    ELSE 0 END,
					LastYearToPeriodPresentationJournals = ISNULL(LastYearToPeriodPresentationJournals, 0) + CASE WHEN @IncludeLastYearToPeriod = 1 THEN ISNULL(@TotalLastYearPresentationJournals, 0)    ELSE 0 END,
					YearToPeriod                         = ISNULL(YearToPeriod, 0)                         + CASE WHEN @IncludeYearToPeriod     = 1 THEN ISNULL(Sums.Total, 0)                            ELSE 0 END,
					TotalLastYear                        = ISNULL(TotalLastYear, 0)                        + CASE WHEN @IncludeTotalLastYear    = 1 THEN ISNULL(@TotalLastYear, 0)                        ELSE 0 END,
					LastYearToPeriod                     = ISNULL(LastYearToPeriod, 0)                     + CASE WHEN @IncludeLastYearToPeriod = 1 THEN ISNULL(@TotalLastYear, 0)                        ELSE 0 END
				FROM (
					SELECT  SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
							SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE   AG_AccountType = 'P&L'
						AND AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodCurrentYearBegin
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')) Sums
				WHERE 
					CASE 
						WHEN @Language = '' THEN #PL.AccountNumber
						WHEN @Language = 'ZH-CN' THEN #PL.GLAccountNum
					END = @PLAppropriationAccount
			END -- @IncludeYearToPeriod = 1 OR @IncludeTotalLastYear = 1 OR @IncludeLastYearToPeriod = 1
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE
					#PL 
				SET YearToPeriodStandard = ISNULL(YearToPeriodStandard, 0) + Sums.Standard,
					YearToPeriodPresentationJournals = ISNULL(YearToPeriodPresentationJournals, 0) + Sums.Total - Sums.Standard,
					YearToPeriod = ISNULL(YearToPeriod, 0) + Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_GB,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE   AG_AccountType = 'P&L' AND	
						AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodCurrentYearBegin
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '') 
					GROUP BY AccGLAggregate.AA_GB) Sums
				WHERE 
					CASE 
						WHEN @Language = '' THEN #PL.AccountNumber
						WHEN @Language = 'ZH-CN' THEN #PL.GLAccountNum
					END = @PLAppropriationAccount
					AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1 OR @IncludeLastYearToPeriod = 1 
			BEGIN
				UPDATE 
					#PL 
				SET TotalLastYearStandard                = ISNULL(TotalLastYearStandard, 0)                + CASE WHEN @IncludeTotalLastYear    = 1 THEN Sums.Standard              ELSE 0 END,
					TotalLastYearPresentationJournals    = ISNULL(TotalLastYearPresentationJournals, 0)    + CASE WHEN @IncludeTotalLastYear    = 1 THEN Sums.Total - Sums.Standard ELSE 0 END,
					TotalLastYear                        = ISNULL(TotalLastYear, 0)                        + CASE WHEN @IncludeTotalLastYear    = 1 THEN Sums.Total                 ELSE 0 END, 
					LastYearToPeriodStandard             = ISNULL(LastYearToPeriodStandard, 0)             + CASE WHEN @IncludeLastYearToPeriod = 1 THEN Sums.Standard              ELSE 0 END,
					LastYearToPeriodPresentationJournals = ISNULL(LastYearToPeriodPresentationJournals, 0) + CASE WHEN @IncludeLastYearToPeriod = 1 THEN Sums.Total - Sums.Standard ELSE 0 END,
					LastYearToPeriod                     = ISNULL(LastYearToPeriod, 0)                     + CASE WHEN @IncludeLastYearToPeriod = 1 THEN Sums.Total                 ELSE 0 END
				FROM (
					SELECT  AccGLAggregate.AA_GB,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AG_AccountType = 'P&L' AND	
						AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodLastYearBegin
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '') 
					GROUP BY AccGLAggregate.AA_GB) Sums
				WHERE 
					CASE 
						WHEN @Language = '' THEN #PL.AccountNumber
						WHEN @Language = 'ZH-CN' THEN #PL.GLAccountNum
					END = @PLAppropriationAccount
					AND Sums.AA_GB = #PL.BranchPK
			END -- @IncludeTotalLastYear = 1 OR @IncludeLastYearToPeriod = 1 
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			IF @IncludeYearToPeriod = 1
			BEGIN
				UPDATE
					#PL 
				SET YearToPeriodStandard = ISNULL(YearToPeriodStandard, 0) + Sums.Standard,
					YearToPeriodPresentationJournals = ISNULL(YearToPeriodPresentationJournals, 0) + Sums.Total - Sums.Standard,
					YearToPeriod = ISNULL(YearToPeriod, 0) + Sums.Total
				FROM (
					SELECT  AccGLAggregate.AA_GE,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AG_AccountType = 'P&L' AND	
						AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodCurrentYearBegin
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '') 
					GROUP BY AccGLAggregate.AA_GE) Sums
				WHERE 
					CASE 
						WHEN @Language = '' THEN #PL.AccountNumber
						WHEN @Language = 'ZH-CN' THEN #PL.GLAccountNum
					END = @PLAppropriationAccount
					AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeYearToPeriod = 1

			IF @IncludeTotalLastYear = 1 OR @IncludeLastYearToPeriod = 1
			BEGIN
				UPDATE 
					#PL 
				SET TotalLastYearStandard                = ISNULL(TotalLastYearStandard, 0)                + CASE WHEN @IncludeTotalLastYear    = 1 THEN Sums.Standard              ELSE 0 END,
					TotalLastYearPresentationJournals    = ISNULL(TotalLastYearPresentationJournals, 0)    + CASE WHEN @IncludeTotalLastYear    = 1 THEN Sums.Total - Sums.Standard ELSE 0 END,
					TotalLastYear                        = ISNULL(TotalLastYear, 0)                        + CASE WHEN @IncludeTotalLastYear    = 1 THEN Sums.Total                 ELSE 0 END, 
					LastYearToPeriodStandard             = ISNULL(LastYearToPeriodStandard, 0)             + CASE WHEN @IncludeLastYearToPeriod = 1 THEN Sums.Standard              ELSE 0 END,
					LastYearToPeriodPresentationJournals = ISNULL(LastYearToPeriodPresentationJournals, 0) + CASE WHEN @IncludeLastYearToPeriod = 1 THEN Sums.Total - Sums.Standard ELSE 0 END,
					LastYearToPeriod                     = ISNULL(LastYearToPeriod, 0)                     + CASE WHEN @IncludeLastYearToPeriod = 1 THEN Sums.Total                 ELSE 0 END
				FROM (
					SELECT  AccGLAggregate.AA_GE,
						SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
						SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
					FROM 
						dbo.AccGLAggregate 
						INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
						INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
					WHERE 
						AG_AccountType = 'P&L' AND	
						AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodLastYearBegin
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '') 
					GROUP BY AccGLAggregate.AA_GE) Sums
				WHERE 
					CASE 
						WHEN @Language = '' THEN #PL.AccountNumber
						WHEN @Language = 'ZH-CN' THEN #PL.GLAccountNum
					END = @PLAppropriationAccount
					AND Sums.AA_GE = #PL.DepartmentPK
			END -- @IncludeTotalLastYear = 1 OR @IncludeLastYearToPeriod = 1
		END
	END
	--------------------------------------------------------------------------------------------
	-- UPDATE #PL with PeriodLastYear
	--------------------------------------------------------------------------------------------
	IF @IncludePeriodLastYear = 1
	BEGIN
		IF @TSGroupBy = ''
		BEGIN
			UPDATE #PL SET PeriodLastYearStandard = Sums.Standard, PeriodLastYearPresentationJournals = Sums.Total - Sums.Standard, PeriodLastYear = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period = @PeriodLastYear
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG) Sums
			 WHERE Sums.AA_AG = #PL.AccountPK
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			UPDATE #PL SET PeriodLastYearStandard = Sums.Standard, PeriodLastYearPresentationJournals = Sums.Total - Sums.Standard, PeriodLastYear = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GB, 
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period = @PeriodLastYear
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GB) Sums
			WHERE Sums.AA_AG = #PL.AccountPK AND Sums.AA_GB = #PL.BranchPK
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			UPDATE #PL SET PeriodLastYearStandard = Sums.Standard, PeriodLastYearPresentationJournals = Sums.Total - Sums.Standard, PeriodLastYear = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GE, 
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND AccGLAggregate.AA_Period = @PeriodLastYear
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GE) Sums
			WHERE Sums.AA_AG = #PL.AccountPK AND Sums.AA_GE = #PL.DepartmentPK
		END
	END -- @IncludePeriodLastYear = 1

	--------------------------------------------------------------------------------------------
	-- UPDATE #PL with LastYearToPeriod
	--------------------------------------------------------------------------------------------
	IF @IncludeLastYearToPeriod = 1
	BEGIN
		IF @TSGroupBy = ''
		BEGIN
			UPDATE #PL SET LastYearToPeriodStandard = Sums.Standard, LastYearToPeriodPresentationJournals = Sums.Total - Sums.Standard, LastYearToPeriod = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND AccGLAggregate.AA_Period <= @PeriodLastYear) 
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG) Sums
			WHERE (#PL.AccountNumber <> @PLAppropriationAccount or @PLAppropriationAccount ='') AND Sums.AA_AG = #PL.AccountPK 
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			UPDATE #PL SET LastYearToPeriodStandard = Sums.Standard, LastYearToPeriodPresentationJournals = Sums.Total - Sums.Standard, LastYearToPeriod = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GB,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND AccGLAggregate.AA_Period <= @PeriodLastYear) 
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GB) Sums
			WHERE (#PL.AccountNumber <> @PLAppropriationAccount or @PLAppropriationAccount ='') AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GB = #PL.BranchPK
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			UPDATE #PL SET LastYearToPeriodStandard = Sums.Standard, LastYearToPeriodPresentationJournals = Sums.Total - Sums.Standard, LastYearToPeriod = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GE,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND AccGLAggregate.AA_Period <= @PeriodLastYear) 
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GE) Sums
			WHERE (#PL.AccountNumber <> @PLAppropriationAccount or @PLAppropriationAccount ='') AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GE = #PL.DepartmentPK
		END
	END -- @IncludeLastYearToPeriod = 1

	--------------------------------------------------------------------------------------------
	-- UPDATE #PL with TotalLastYear
	--------------------------------------------------------------------------------------------
	IF @IncludeTotalLastYear = 1
	BEGIN
		IF @TSGroupBy = ''
		BEGIN
			UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND AccGLAggregate.AA_Period <= @PeriodLastYearEnd) 
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG) Sums
			WHERE (#PL.AccountNumber <> @PLAppropriationAccount or @PLAppropriationAccount ='') AND Sums.AA_AG = #PL.AccountPK 
		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN
			UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total
			FROM (
				SELECT  AccGLAggregate.AA_AG, AccGLAggregate.AA_GB,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND AccGLAggregate.AA_Period <= @PeriodLastYearEnd)	
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GB) Sums
			WHERE (#PL.AccountNumber <> @PLAppropriationAccount or @PLAppropriationAccount ='') AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GB = #PL.BranchPK
		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN
			UPDATE #PL SET TotalLastYearStandard = Sums.Standard, TotalLastYearPresentationJournals = Sums.Total - Sums.Standard, TotalLastYear = Sums.Total
			FROM (
				SELECT 	AccGLAggregate.AA_AG, AccGLAggregate.AA_GE,
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total
				FROM 
					dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE 	AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodLastYearBegin AND AccGLAggregate.AA_Period <= @PeriodLastYearEnd)	
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				GROUP BY AccGLAggregate.AA_AG, AccGLAggregate.AA_GE) Sums
			WHERE (#PL.AccountNumber <> @PLAppropriationAccount or @PLAppropriationAccount ='') AND Sums.AA_AG = #PL.AccountPK AND Sums.AA_GE = #PL.DepartmentPK
		END
	END -- @IncludeTotalLastYear = 1

	--------------------------------------------------------------------------------------------
	-- CHINA ONLY UPDATE CurrentYearMovement Credit/Debit
	--------------------------------------------------------------------------------------------
	IF @Language = 'ZH-CN'
	BEGIN
		UPDATE #PL SET CurrentYearMovement = 
			(
				SELECT SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) * -1 
				FROM dbo.AccGLAggregate
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
				WHERE AccGLAggregate.AA_GC = @CompanyPK AND (AccGLAggregate.AA_Period >= @PeriodCurrentYearBegin AND AccGLAggregate.AA_Period <= @Period)
					AND AccGLAggregate.AA_AG = #PL.AccountPK
					AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = ''
			)
		)
	END

	--------------------------------------------------------------------------------------------
	-- UPDATE BUDGET
	--------------------------------------------------------------------------------------------
	IF @IncludeBudget = 'Y'
	BEGIN
		IF @TSGroupBy = ''
		BEGIN

			UPDATE #PL SET BudgetCurrentPeriod = 
				(
					SELECT SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))) 
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE dbo.AccGLBudgetLines.AD_Period = @Period AND AccGLBudget.AU_AG = #PL.AccountPK
				)

			UPDATE #PL SET BudgetYearToPeriod = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodCurrentYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @Period)
						AND AccGLBudget.AU_AG = #PL.AccountPK
				)

			UPDATE #PL SET BudgetLastYearTotal = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodLastYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @PeriodLastYearEnd)
						AND AccGLBudget.AU_AG = #PL.AccountPK
				)
		
			UPDATE #PL SET TotalYearBudget = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodCurrentYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @PeriodYearEnd)
						AND AccGLBudget.AU_AG = #PL.AccountPK
				)

		END
		ELSE IF @TSGroupBy = 'Branch' OR @TSGroupBy = 'Mgt'
		BEGIN

			UPDATE #PL SET BudgetCurrentPeriod = 
				(
					SELECT SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))) 
					FROM dbo.AccGLBudget 
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE dbo.AccGLBudgetLines.AD_Period = @Period AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.BranchPK = AU_GB
				)

			UPDATE #PL SET BudgetYearToPeriod = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodCurrentYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @Period)
						AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.BranchPK = AU_GB
				)

			UPDATE #PL SET BudgetLastYearTotal = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0)
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodLastYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @PeriodLastYearEnd)
						AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.BranchPK = AU_GB
				)
		
			UPDATE #PL SET TotalYearBudget = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget 
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodCurrentYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @PeriodYearEnd)
						AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.BranchPK = AU_GB
			)

		END
		ELSE IF @TSGroupBy = 'Department'
		BEGIN

			UPDATE #PL SET BudgetCurrentPeriod = 
				(
					SELECT SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4)))
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE dbo.AccGLBudgetLines.AD_Period = @Period AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.DepartmentPK = AU_GE
				)

			UPDATE #PL SET BudgetYearToPeriod = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget 
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodCurrentYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @Period)
						AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.DepartmentPK = AU_GE
				)

			UPDATE #PL SET BudgetLastYearTotal = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0) 
					FROM dbo.AccGLBudget
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodLastYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @PeriodLastYearEnd)
						AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.DepartmentPK = AU_GE
				)
		
			UPDATE #PL SET TotalYearBudget = 
				(
					SELECT ISNULL(MIN(AccGLBudget.AU_Opening), 0) + ISNULL(SUM(CAST(AccGLBudgetLines.AD_Amount AS DECIMAL(28,4))), 0)
					FROM dbo.AccGLBudget 
						INNER JOIN dbo.AccGLBudgetLines ON dbo.AccGLBudgetLines.AD_AU = AccGLBudget.AU_PK
						INNER JOIN #Branch ON AccGLBudget.AU_GB = #Branch.GBPK
						INNER JOIN #Department ON AccGLBudget.AU_GE = #Department.GEPK
					WHERE (AccGLBudgetLines.AD_Period >= @PeriodCurrentYearBegin AND dbo.AccGLBudgetLines.AD_Period <= @PeriodYearEnd)
						AND AccGLBudget.AU_AG = #PL.AccountPK
						AND #PL.DepartmentPK = AU_GE
				)
	
		END
	END

	--------------------------------------------------------------------------------------------
	-- Update Alternate Accounts
	--------------------------------------------------------------------------------------------
	IF (@ReportType = 'BSH' OR @ReportType = 'TBS')
	BEGIN
		IF @AltAccountsListFromPeriodAnalysis IS NULL
		BEGIN
		  -- ALT DR Accounts
			UPDATE #PL SET 
				#PL.CurrentPeriodStandard = ISNULL(#PL.CurrentPeriodStandard, 0) + Sums.CurrentPeriodStandard,
				#PL.CurrentPeriodPresentationJournals = ISNULL(#PL.CurrentPeriodPresentationJournals, 0) + Sums.CurrentPeriodPresentationJournals,
				#PL.CurrentPeriod = ISNULL(#PL.CurrentPeriod, 0) + Sums.CurrentPeriod,
				#PL.YearToPeriodStandard = ISNULL(#PL.YearToPeriodStandard, 0) + Sums.YearToPeriodStandard,
				#PL.YearToPeriodPresentationJournals = ISNULL(#PL.YearToPeriodPresentationJournals, 0) + Sums.YearToPeriodPresentationJournals,
				#PL.YearToPeriod = ISNULL(#PL.YearToPeriod, 0) + Sums.YearToPeriod
			FROM (
				SELECT	
					PL2.AlternateAccount,
					SUM(IIF(PL2.YearToPeriodStandard < 0, PL2.CurrentPeriodStandard, 0)) CurrentPeriodStandard,
					SUM(IIF(PL2.YearToPeriodPresentationJournals < 0, PL2.CurrentPeriodPresentationJournals, 0)) CurrentPeriodPresentationJournals,
					SUM(IIF(PL2.YearToPeriod < 0, PL2.CurrentPeriod, 0)) CurrentPeriod,
					SUM(IIF(PL2.YearToPeriodStandard < 0, PL2.YearToPeriodStandard, 0)) YearToPeriodStandard,
					SUM(IIF(PL2.YearToPeriodPresentationJournals < 0, PL2.YearToPeriodPresentationJournals, 0)) YearToPeriodPresentationJournals,
					SUM(IIF(PL2.YearToPeriod < 0, PL2.YearToPeriod, 0)) YearToPeriod
				FROM #PL PL2
				WHERE	PL2.DebitCredit = 'DR' AND PL2.AlternateAccount IS NOT NULL 
				GROUP BY PL2.AlternateAccount) Sums
			WHERE #PL.AccountType = 'ALT' AND #PL.AccountNumber = Sums.AlternateAccount

			DELETE FROM #PL WHERE AccountType = 'BSH' AND DebitCredit = 'DR' AND YearToPeriod < 0 AND AlternateAccount IS NOT NULL

		  -- CR Accounts
			UPDATE #PL SET 
				#PL.CurrentPeriodStandard = ISNULL(#PL.CurrentPeriodStandard, 0) + Sums.CurrentPeriodStandard,
				#PL.CurrentPeriodPresentationJournals = ISNULL(#PL.CurrentPeriodPresentationJournals, 0) + Sums.CurrentPeriodPresentationJournals,
				#PL.CurrentPeriod = ISNULL(#PL.CurrentPeriod, 0) + Sums.CurrentPeriod,
				#PL.YearToPeriodStandard = ISNULL(#PL.YearToPeriodStandard, 0) + Sums.YearToPeriodStandard,
				#PL.YearToPeriodPresentationJournals = ISNULL(#PL.YearToPeriodPresentationJournals, 0) + Sums.YearToPeriodPresentationJournals,
				#PL.YearToPeriod = ISNULL(#PL.YearToPeriod, 0) + Sums.YearToPeriod
			FROM (
				SELECT	
					PL2.AlternateAccount AlternateAccount,
					SUM(IIF(PL2.YearToPeriodStandard > 0, PL2.CurrentPeriodStandard, 0)) CurrentPeriodStandard,
					SUM(IIF(PL2.YearToPeriodPresentationJournals > 0, PL2.CurrentPeriodPresentationJournals, 0)) CurrentPeriodPresentationJournals,
					SUM(IIF(PL2.YearToPeriod > 0, PL2.CurrentPeriod, 0)) CurrentPeriod,
					SUM(IIF(PL2.YearToPeriodStandard > 0, PL2.YearToPeriodStandard, 0)) YearToPeriodStandard,
					SUM(IIF(PL2.YearToPeriodPresentationJournals > 0, PL2.YearToPeriodPresentationJournals, 0)) YearToPeriodPresentationJournals,
					SUM(IIF(PL2.YearToPeriod > 0, PL2.YearToPeriod, 0)) YearToPeriod
				FROM #PL PL2
				WHERE	PL2.DebitCredit = 'CR' AND PL2.AlternateAccount IS NOT NULL 
				GROUP BY PL2.AlternateAccount) Sums
			WHERE #PL.AccountType = 'ALT' AND #PL.AccountNumber = Sums.AlternateAccount
	
			DELETE FROM #PL WHERE AccountType = 'BSH' AND DebitCredit = 'CR' AND YearToPeriod > 0 AND AlternateAccount IS NOT NULL	  
		END
		ELSE
		BEGIN
			SELECT * INTO #ALTACCOUNTLIST FROM dbo.SplitStringToTable(@AltAccountsListFromPeriodAnalysis, DEFAULT)
			-- ALT DR Accounts
			UPDATE #PL SET 
				#PL.CurrentPeriodStandard = ISNULL(#PL.CurrentPeriodStandard, 0) + Sums.CurrentPeriodStandard,
				#PL.CurrentPeriodPresentationJournals = ISNULL(#PL.CurrentPeriodPresentationJournals, 0) + Sums.CurrentPeriodPresentationJournals,
				#PL.CurrentPeriod = ISNULL(#PL.CurrentPeriod, 0) + Sums.CurrentPeriod,
				#PL.YearToPeriodStandard = ISNULL(#PL.YearToPeriodStandard, 0) + Sums.YearToPeriodStandard,
				#PL.YearToPeriodPresentationJournals = ISNULL(#PL.YearToPeriodPresentationJournals, 0) + Sums.YearToPeriodPresentationJournals,
				#PL.YearToPeriod = ISNULL(#PL.YearToPeriod, 0) + Sums.YearToPeriod
			FROM (
				SELECT 
					PL2.AlternateAccount AlternateAccount,
					SUM(ISNULL(PL2.CurrentPeriodStandard, 0)) CurrentPeriodStandard,
					SUM(ISNULL(PL2.CurrentPeriodPresentationJournals, 0)) CurrentPeriodPresentationJournals,
					SUM(ISNULL(PL2.CurrentPeriod, 0)) CurrentPeriod,
					SUM(ISNULL(PL2.YearToPeriodStandard, 0)) YearToPeriodStandard,
					SUM(ISNULL(PL2.YearToPeriodPresentationJournals, 0)) YearToPeriodPresentationJournals,
					SUM(ISNULL(PL2.YearToPeriod, 0)) YearToPeriod
				FROM #PL PL2
				WHERE	PL2.DebitCredit = 'DR' AND PL2.AlternateAccount IS NOT NULL 
				GROUP BY PL2.AlternateAccount) Sums
			WHERE #PL.AccountType = 'ALT' AND #PL.AccountNumber = Sums.AlternateAccount AND #PL.AccountNumber IN (SELECT value from #ALTACCOUNTLIST)

			DELETE FROM #PL WHERE AccountType = 'BSH' AND DebitCredit = 'DR' AND AlternateAccount IS NOT NULL AND AlternateAccount IN (SELECT value from #ALTACCOUNTLIST)

		  -- CR Accounts
			UPDATE #PL SET 
				#PL.CurrentPeriodStandard = ISNULL(#PL.CurrentPeriodStandard, 0) + Sums.CurrentPeriodStandard,
				#PL.CurrentPeriodPresentationJournals = ISNULL(#PL.CurrentPeriodPresentationJournals, 0) + Sums.CurrentPeriodPresentationJournals,
				#PL.CurrentPeriod = ISNULL(#PL.CurrentPeriod, 0) + Sums.CurrentPeriod,
				#PL.YearToPeriodStandard = ISNULL(#PL.YearToPeriodStandard, 0) + Sums.YearToPeriodStandard,
				#PL.YearToPeriodPresentationJournals = ISNULL(#PL.YearToPeriodPresentationJournals, 0) + Sums.YearToPeriodPresentationJournals,
				#PL.YearToPeriod = ISNULL(#PL.YearToPeriod, 0) + Sums.YearToPeriod
			FROM (
				SELECT 
					PL2.AlternateAccount AlternateAccount,
					SUM(ISNULL(PL2.CurrentPeriodStandard, 0)) CurrentPeriodStandard,
					SUM(ISNULL(PL2.CurrentPeriodPresentationJournals, 0)) CurrentPeriodPresentationJournals,
					SUM(ISNULL(PL2.CurrentPeriod, 0)) CurrentPeriod,
					SUM(ISNULL(PL2.YearToPeriodStandard, 0)) YearToPeriodStandard,
					SUM(ISNULL(PL2.YearToPeriodPresentationJournals, 0)) YearToPeriodPresentationJournals,
					SUM(ISNULL(PL2.YearToPeriod, 0)) YearToPeriod
				FROM #PL PL2
				WHERE	PL2.DebitCredit = 'CR' AND PL2.AlternateAccount IS NOT NULL 
				GROUP BY PL2.AlternateAccount) Sums
			WHERE #PL.AccountType = 'ALT' AND #PL.AccountNumber = Sums.AlternateAccount AND #PL.AccountNumber IN (SELECT value from #ALTACCOUNTLIST)
	
		  DELETE FROM #PL WHERE AccountType = 'BSH' AND DebitCredit = 'CR' AND AlternateAccount IS NOT NULL AND AlternateAccount IN (SELECT value from #ALTACCOUNTLIST)
	END
	IF @ReportType = 'BSH'
		BEGIN
		UPDATE #PL SET AccountType = 'BSH' WHERE AccountType = 'ALT'
		END
	END

	--------------------------------------------------------------------------------------------
	-- Update TTL
	--------------------------------------------------------------------------------------------
	IF @ReportType <> 'TBS' AND (@TSGroupBy = '' OR @SplitDebitCredit = 'N')
	BEGIN
		DECLARE Cursor1 CURSOR FOR SELECT AccountPK, AccountNumberForTotals, TTL FROM #PL WHERE AccountType = 'TTL'
		OPEN Cursor1
		FETCH NEXT FROM Cursor1 INTO @AccountPK, @AccountNumber, @TTL
		WHILE (@@FETCH_STATUS <> -1)
		BEGIN
			SELECT @LastTTLAccNumber = (SELECT MAX(AccountNumberForTotals) 
			FROM #PL WHERE AccountType = 'TTL' AND AccountNumberForTotals < @AccountNumber AND TTL >= @TTL)
		
			SELECT @LastTTLAccNumber = ISNULL(@LastTTLAccNumber, (SELECT MIN(AccountNumberForTotals) FROM #PL))
	
			UPDATE #PL SET 
				CurrentPeriodStandard = Sums.CurrentPeriodStandard,
				CurrentPeriodPresentationJournals = Sums.CurrentPeriodPresentationJournals,
				CurrentPeriod = Sums.CurrentPeriod,
				YearToPeriodStandard = Sums.YearToPeriodStandard,
				YearToPeriodPresentationJournals = Sums.YearToPeriodPresentationJournals,
				YearToPeriod = Sums.YearToPeriod,
				PeriodLastYearStandard = Sums.PeriodLastYearStandard,
				PeriodLastYearPresentationJournals = Sums.PeriodLastYearPresentationJournals,
				PeriodLastYear = Sums.PeriodLastYear,
				LastYearToPeriodStandard = Sums.LastYearToPeriodStandard,
				LastYearToPeriodPresentationJournals = Sums.LastYearToPeriodPresentationJournals,
				LastYearToPeriod = Sums.LastYearToPeriod,
				TotalLastYearStandard = Sums.TotalLastYearStandard,
				TotalLastYearPresentationJournals = Sums.TotalLastYearPresentationJournals,
				TotalLastYear = Sums.TotalLastYear,
				BudgetCurrentPeriod = Sums.BudgetCurrentPeriod,
				BudgetYearToPeriod = Sums.BudgetYearToPeriod,
				BudgetLastYearTotal = Sums.BudgetLastYearTotal,
				TotalYearBudget = Sums.TotalYearBudget
			FROM (
				SELECT 
					SUM(PL2.CurrentPeriodStandard) CurrentPeriodStandard,
					SUM(PL2.CurrentPeriodPresentationJournals) CurrentPeriodPresentationJournals,
					SUM(PL2.CurrentPeriod) CurrentPeriod,
					SUM(PL2.YearToPeriodStandard) YearToPeriodStandard,
					SUM(PL2.YearToPeriodPresentationJournals) YearToPeriodPresentationJournals,
					SUM(PL2.YearToPeriod) YearToPeriod,
					SUM(PL2.PeriodLastYearStandard) PeriodLastYearStandard,
					SUM(PL2.PeriodLastYearPresentationJournals) PeriodLastYearPresentationJournals,
					SUM(PL2.PeriodLastYear) PeriodLastYear,
					SUM(PL2.LastYearToPeriodStandard) LastYearToPeriodStandard,
					SUM(PL2.LastYearToPeriodPresentationJournals) LastYearToPeriodPresentationJournals,
					SUM(PL2.LastYearToPeriod) LastYearToPeriod,
					SUM(PL2.TotalLastYearStandard) TotalLastYearStandard,
					SUM(PL2.TotalLastYearPresentationJournals) TotalLastYearPresentationJournals,
					SUM(PL2.TotalLastYear) TotalLastYear,
					SUM(PL2.BudgetCurrentPeriod) BudgetCurrentPeriod,
					SUM(PL2.BudgetYearToPeriod) BudgetYearToPeriod,
					SUM(PL2.BudgetLastYearTotal) BudgetLastYearTotal,
					SUM(PL2.TotalYearBudget) TotalYearBudget
				FROM #PL PL2 
				WHERE	(PL2.AccountNumberForTotals >= @LastTTLAccNumber AND PL2.AccountNumberForTotals < @AccountNumber)
						AND PL2.AccountType IN ('P&L', 'BSH')) Sums
			WHERE #PL.AccountPK = @AccountPK
	
			FETCH NEXT FROM Cursor1 INTO @AccountPK, @AccountNumber, @TTL
		END
		DEALLOCATE Cursor1
	END

	--------------------------------------------------------------------------------------------
	-- Update Consolidate Accounts
	--------------------------------------------------------------------------------------------
	IF @ReportType <> 'TBS' AND (@TSGroupBy = '' OR @SplitDebitCredit = 'N')
	BEGIN
		UPDATE #PL SET 
			CurrentPeriodStandard = Sums.CurrentPeriodStandard,
			CurrentPeriodPresentationJournals = Sums.CurrentPeriodPresentationJournals,
			CurrentPeriod = Sums.CurrentPeriod,
			YearToPeriodStandard = Sums.YearToPeriodStandard,
			YearToPeriodPresentationJournals = Sums.YearToPeriodPresentationJournals,
			YearToPeriod = Sums.YearToPeriod,
			PeriodLastYearStandard = Sums.PeriodLastYearStandard,
			PeriodLastYearPresentationJournals = Sums.PeriodLastYearPresentationJournals,
			PeriodLastYear = Sums.PeriodLastYear,
			LastYearToPeriodStandard = Sums.LastYearToPeriodStandard,
			LastYearToPeriodPresentationJournals = Sums.LastYearToPeriodPresentationJournals,
			LastYearToPeriod = Sums.LastYearToPeriod,
			TotalLastYearStandard = Sums.TotalLastYearStandard,
			TotalLastYearPresentationJournals = Sums.TotalLastYearPresentationJournals,
			TotalLastYear = Sums.TotalLastYear,
			BudgetCurrentPeriod = Sums.BudgetCurrentPeriod,
			BudgetYearToPeriod = Sums.BudgetYearToPeriod,
			BudgetLastYearTotal = Sums.BudgetLastYearTotal,
			TotalYearBudget = Sums.TotalYearBudget
		FROM (
			SELECT 
				PL2.ConsolidateAccount,
				SUM(PL2.CurrentPeriodStandard) CurrentPeriodStandard,
				SUM(PL2.CurrentPeriodPresentationJournals) CurrentPeriodPresentationJournals,
				SUM(PL2.CurrentPeriod) CurrentPeriod,
				SUM(PL2.YearToPeriodStandard) YearToPeriodStandard,
				SUM(PL2.YearToPeriodPresentationJournals) YearToPeriodPresentationJournals,
				SUM(PL2.YearToPeriod) YearToPeriod,
				SUM(PL2.PeriodLastYearStandard) PeriodLastYearStandard,
				SUM(PL2.PeriodLastYearPresentationJournals) PeriodLastYearPresentationJournals,
				SUM(PL2.PeriodLastYear) PeriodLastYear,
				SUM(PL2.LastYearToPeriodStandard) LastYearToPeriodStandard,
				SUM(PL2.LastYearToPeriodPresentationJournals) LastYearToPeriodPresentationJournals,
				SUM(PL2.LastYearToPeriod) LastYearToPeriod,
				SUM(PL2.TotalLastYearStandard) TotalLastYearStandard,
				SUM(PL2.TotalLastYearPresentationJournals) TotalLastYearPresentationJournals,
				SUM(PL2.TotalLastYear) TotalLastYear,
				SUM(PL2.BudgetCurrentPeriod) BudgetCurrentPeriod,
				SUM(PL2.BudgetYearToPeriod) BudgetYearToPeriod,
				SUM(PL2.BudgetLastYearTotal) BudgetLastYearTotal,
				SUM(PL2.TotalYearBudget) TotalYearBudget
			FROM #PL PL2 
			GROUP BY PL2.ConsolidateAccount) Sums
		WHERE AccountType = 'CLN' AND #PL.AccountNumber = Sums.ConsolidateAccount
	END
	--------------------------------------------------------------------------------------------
	-- APPLY Summary Type & InclZeroBal
	--------------------------------------------------------------------------------------------

	IF @InclZeroBal <> 'Y'
	BEGIN
	
		SELECT * INTO #ABSTotalPL
		FROM #PL
	
		DECLARE Cursor1 CURSOR FOR SELECT AccountPK, AccountNumberForTotals, TTL FROM #ABSTotalPL WHERE AccountType = 'TTL'
		OPEN Cursor1
		FETCH NEXT FROM Cursor1 INTO @AccountPK, @AccountNumber, @TTL
		WHILE (@@FETCH_STATUS <> -1)
		BEGIN
			SELECT @LastTTLAccNumber = (SELECT MAX(AccountNumberForTotals) FROM #ABSTotalPL WHERE AccountType = 'TTL'
				AND AccountNumberForTotals < @AccountNumber AND TTL >= @TTL)
		
			SELECT @LastTTLAccNumber = ISNULL(@LastTTLAccNumber, (SELECT MIN(AccountNumberForTotals) FROM #ABSTotalPL))
	
			UPDATE #ABSTotalPL SET 
				CurrentPeriodStandard = Sums.CurrentPeriodStandard,
				CurrentPeriodPresentationJournals = Sums.CurrentPeriodPresentationJournals,
				CurrentPeriod = Sums.CurrentPeriod,
				YearToPeriodStandard = Sums.YearToPeriodStandard,
				YearToPeriodPresentationJournals = Sums.YearToPeriodPresentationJournals,
				YearToPeriod = Sums.YearToPeriod,
				PeriodLastYearStandard = Sums.PeriodLastYearStandard,
				PeriodLastYearPresentationJournals = Sums.PeriodLastYearPresentationJournals,
				PeriodLastYear = Sums.PeriodLastYear,
				LastYearToPeriodStandard = Sums.LastYearToPeriodStandard,
				LastYearToPeriodPresentationJournals = Sums.LastYearToPeriodPresentationJournals,
				LastYearToPeriod = Sums.LastYearToPeriod,
				TotalLastYearStandard = Sums.TotalLastYearStandard,
				TotalLastYearPresentationJournals = Sums.TotalLastYearPresentationJournals,
				TotalLastYear = Sums.TotalLastYear,
				BudgetCurrentPeriod = Sums.BudgetCurrentPeriod,
				BudgetYearToPeriod = Sums.BudgetYearToPeriod,
				BudgetLastYearTotal = Sums.BudgetLastYearTotal,
				TotalYearBudget = Sums.TotalYearBudget
			FROM (
				SELECT 
					SUM(ABS(PL2.CurrentPeriodStandard)) CurrentPeriodStandard,
					SUM(ABS(PL2.CurrentPeriodPresentationJournals)) CurrentPeriodPresentationJournals,
					SUM(ABS(PL2.CurrentPeriod)) CurrentPeriod,
					SUM(ABS(PL2.YearToPeriodStandard)) YearToPeriodStandard,
					SUM(ABS(PL2.YearToPeriodPresentationJournals)) YearToPeriodPresentationJournals,
					SUM(ABS(PL2.YearToPeriod)) YearToPeriod,
					SUM(ABS(PL2.PeriodLastYearStandard)) PeriodLastYearStandard,
					SUM(ABS(PL2.PeriodLastYearPresentationJournals)) PeriodLastYearPresentationJournals,
					SUM(ABS(PL2.PeriodLastYear)) PeriodLastYear,
					SUM(ABS(PL2.LastYearToPeriodStandard)) LastYearToPeriodStandard,
					SUM(ABS(PL2.LastYearToPeriodPresentationJournals)) LastYearToPeriodPresentationJournals,
					SUM(ABS(PL2.LastYearToPeriod)) LastYearToPeriod,
					SUM(ABS(PL2.TotalLastYearStandard)) TotalLastYearStandard,
					SUM(ABS(PL2.TotalLastYearPresentationJournals)) TotalLastYearPresentationJournals,
					SUM(ABS(PL2.TotalLastYear)) TotalLastYear,
					SUM(ABS(PL2.BudgetCurrentPeriod)) BudgetCurrentPeriod,
					SUM(ABS(PL2.BudgetYearToPeriod)) BudgetYearToPeriod,
					SUM(ABS(PL2.BudgetLastYearTotal)) BudgetLastYearTotal,
					SUM(ABS(PL2.TotalYearBudget)) TotalYearBudget
				FROM #ABSTotalPL PL2 
				WHERE (PL2.AccountNumberForTotals >= @LastTTLAccNumber AND PL2.AccountNumberForTotals < @AccountNumber)
					AND PL2.AccountType IN ('P&L', 'BSH')) Sums
			WHERE #ABSTotalPL.AccountPK = @AccountPK
	
			FETCH NEXT FROM Cursor1 INTO @AccountPK, @AccountNumber, @TTL
		END
		DEALLOCATE Cursor1

		DELETE FROM #PL 
			WHERE AccountType IN ('HDR', 'TTL') 
			AND ( 
				AccountPK IN 
					(
					SELECT 	h.HeaderDependsOnTotal 
					FROM #PL h
						INNER JOIN #ABSTotalPL t on h.HeaderDependsOnTotal = t.AccountPK  
					WHERE 
						(t.CurrentPeriod IS NULL OR t.CurrentPeriod = 0)
						AND (t.YearToPeriod IS NULL OR t.YearToPeriod = 0) 
						AND (t.PeriodLastYear IS NULL OR t.PeriodLastYear = 0)
						AND (t.LastYearToPeriod IS NULL OR t.LastYearToPeriod = 0)
						AND (t.TotalLastYear IS NULL OR t.TotalLastYear = 0)
						AND (t.BudgetCurrentPeriod IS NULL OR t.BudgetCurrentPeriod = 0)
						AND (t.BudgetYearToPeriod IS NULL OR t.BudgetYearToPeriod = 0)
						AND (t.BudgetLastYearTotal IS NULL OR t.BudgetLastYearTotal = 0)
						AND (t.TotalYearBudget IS NULL OR t.TotalYearBudget = 0)

					UNION ALL

					SELECT 	h.AccountPK 
					FROM #PL h
						INNER JOIN #ABSTotalPL t on h.HeaderDependsOnTotal = t.AccountPK  
					WHERE 
						(t.CurrentPeriod IS NULL OR t.CurrentPeriod = 0)
						AND (t.YearToPeriod IS NULL OR t.YearToPeriod = 0) 
						AND (t.PeriodLastYear IS NULL OR t.PeriodLastYear = 0)
						AND (t.LastYearToPeriod IS NULL OR t.LastYearToPeriod = 0)
						AND (t.TotalLastYear IS NULL OR t.TotalLastYear = 0)
						AND (t.BudgetCurrentPeriod IS NULL OR t.BudgetCurrentPeriod = 0)
						AND (t.BudgetYearToPeriod IS NULL OR t.BudgetYearToPeriod = 0)
						AND (t.BudgetLastYearTotal IS NULL OR t.BudgetLastYearTotal = 0)
						AND (t.TotalYearBudget IS NULL OR t.TotalYearBudget = 0) 
					) 
				) 					

		IF @ReportType <> 'TBS'
		BEGIN
			IF @IncludeBudget = 'Y' AND @BudgetOnly = 'N'
			BEGIN
				DELETE FROM #PL WHERE AccountType IN ('P&L', 'BSH', 'ALT') 
					AND (CurrentPeriod IS NULL OR CurrentPeriod = 0)
					AND (YearToPeriod IS NULL OR YearToPeriod = 0) 
					AND (BudgetCurrentPeriod IS NULL OR BudgetCurrentPeriod = 0)
					AND (BudgetYearToPeriod IS NULL OR BudgetYearToPeriod = 0)
			END
			ELSE IF @BudgetOnly = 'Y'
			BEGIN
				DELETE FROM #PL WHERE AccountType IN ('P&L', 'BSH', 'ALT') 
					AND (BudgetCurrentPeriod IS NULL OR BudgetCurrentPeriod = 0)
					AND (BudgetYearToPeriod IS NULL OR BudgetYearToPeriod = 0)
					AND (BudgetLastYearTotal IS NULL OR BudgetLastYearTotal = 0)
			END
			ELSE
			BEGIN
				DELETE FROM #PL WHERE AccountType IN ('P&L', 'BSH', 'ALT') 
					AND (CurrentPeriod IS NULL OR CurrentPeriod = 0)
					AND (YearToPeriod IS NULL OR YearToPeriod = 0) 
					AND (PeriodLastYear IS NULL OR PeriodLastYear = 0)
					AND (LastYearToPeriod IS NULL OR LastYearToPeriod = 0)
					AND (TotalLastYear IS NULL OR TotalLastYear = 0)
					AND (BudgetCurrentPeriod IS NULL OR BudgetCurrentPeriod = 0)
					AND (BudgetYearToPeriod IS NULL OR BudgetYearToPeriod = 0)
					AND (TotalYearBudget IS NULL OR TotalYearBudget = 0)

				IF @ReportType = 'BSH'
				BEGIN
					DELETE FROM #PL WHERE AccountType IN ('BSH') 
						AND (CurrentPeriod IS NULL OR CurrentPeriod = 0)
						AND (YearToPeriod IS NULL OR YearToPeriod = 0)
						AND (BudgetCurrentPeriod IS NULL OR BudgetCurrentPeriod = 0)
						AND (BudgetYearToPeriod IS NULL OR BudgetYearToPeriod = 0)
						AND (TotalYearBudget IS NULL OR TotalYearBudget = 0)
				END
			END
		END
		ELSE
		BEGIN
			IF @Language = 'ZH-CN'
			BEGIN 
				DELETE FROM #PL WHERE (LastYearToPeriod IS NULL OR LastYearToPeriod = 0)
					AND (CurrentYearMovement IS NULL OR CurrentYearMovement = 0) 
					AND (YearToPeriod IS NULL OR YearToPeriod = 0) 
					AND (CurrentPeriod IS NULL OR CurrentPeriod = 0)
			END
			ELSE
			BEGIN
				DELETE FROM #PL WHERE (YearToPeriod IS NULL OR YearToPeriod = 0) 
					AND (CurrentPeriod IS NULL OR CurrentPeriod = 0)
			END
		END
	END

	IF @SummaryType = 'TTLONLY'
	BEGIN
		DELETE FROM #PL WHERE AccountType <> 'TTL'
	END
	ELSE IF @SummaryType = 'NETONLY'
	BEGIN
		DELETE FROM #PL WHERE AccountNumber NOT IN (@GrossProfitTotalAccount, @NetProfitTotalAccount, @OverHeadTotalAccount)
	END

	--------------------------------------------------------------------------------------------
	-- REPLACE ZERO WITH NULL FOR P&L
	--------------------------------------------------------------------------------------------
	UPDATE #PL SET	
		CurrentPeriodStandard = IIF(CurrentPeriodStandard = 0, NULL, CurrentPeriodStandard),
		CurrentPeriodPresentationJournals = IIF(CurrentPeriodPresentationJournals = 0, NULL, CurrentPeriodPresentationJournals),
		CurrentPeriod = IIF(CurrentPeriod = 0, NULL, CurrentPeriod),
		YearToPeriodStandard = IIF(YearToPeriodStandard = 0, NULL, YearToPeriodStandard),
		YearToPeriodPresentationJournals = IIF(YearToPeriodPresentationJournals = 0, NULL, YearToPeriodPresentationJournals),
		YearToPeriod = IIF(YearToPeriod = 0, NULL, YearToPeriod),
		PeriodLastYearStandard = IIF(PeriodLastYearStandard = 0, NULL, PeriodLastYearStandard),
		PeriodLastYearPresentationJournals = IIF(PeriodLastYearPresentationJournals = 0, NULL, PeriodLastYearPresentationJournals),
		PeriodLastYear = IIF(PeriodLastYear = 0, NULL, PeriodLastYear),
		LastYearToPeriodStandard = IIF(LastYearToPeriodStandard = 0, NULL, LastYearToPeriodStandard),
		LastYearToPeriodPresentationJournals = IIF(LastYearToPeriodPresentationJournals = 0, NULL, LastYearToPeriodPresentationJournals),
		LastYearToPeriod = IIF(LastYearToPeriod = 0, NULL, LastYearToPeriod),
		TotalLastYearStandard = IIF(TotalLastYearStandard = 0, NULL, TotalLastYearStandard),
		TotalLastYearPresentationJournals = IIF(TotalLastYearPresentationJournals = 0, NULL, TotalLastYearPresentationJournals),
		TotalLastYear = IIF(TotalLastYear = 0, NULL, TotalLastYear),
		BudgetCurrentPeriod = IIF(BudgetCurrentPeriod = 0, NULL, BudgetCurrentPeriod),
		BudgetYearToPeriod = IIF(BudgetYearToPeriod = 0, NULL, BudgetYearToPeriod),
		BudgetLastYearTotal = IIF(BudgetLastYearTotal = 0, NULL, BudgetLastYearTotal),
		TotalYearBudget = IIF(TotalYearBudget = 0, NULL, TotalYearBudget)
	WHERE AccountType <> 'TTL'

	--------------------------------------------------------------------------------------------
	-- REPLACE NULL WITH ZERO FOR TTL
	--------------------------------------------------------------------------------------------
	UPDATE #PL SET	
		CurrentPeriodStandard = IIF(CurrentPeriodStandard IS NULL, 0, CurrentPeriodStandard),
		CurrentPeriodPresentationJournals = IIF(CurrentPeriodPresentationJournals IS NULL, 0, CurrentPeriodPresentationJournals),
		CurrentPeriod = IIF(CurrentPeriod IS NULL, 0, CurrentPeriod),
		YearToPeriodStandard = IIF(YearToPeriodStandard IS NULL, 0, YearToPeriodStandard),
		YearToPeriodPresentationJournals = IIF(YearToPeriodPresentationJournals IS NULL, 0, YearToPeriodPresentationJournals),
		YearToPeriod = IIF(YearToPeriod IS NULL, 0, YearToPeriod),
		PeriodLastYearStandard = IIF(PeriodLastYearStandard IS NULL, 0, PeriodLastYearStandard),
		PeriodLastYearPresentationJournals = IIF(PeriodLastYearPresentationJournals IS NULL, 0, PeriodLastYearPresentationJournals),
		PeriodLastYear = IIF(PeriodLastYear IS NULL, 0, PeriodLastYear),
		LastYearToPeriodStandard = IIF(LastYearToPeriodStandard IS NULL, 0, LastYearToPeriodStandard),
		LastYearToPeriodPresentationJournals = IIF(LastYearToPeriodPresentationJournals IS NULL, 0, LastYearToPeriodPresentationJournals),
		LastYearToPeriod = IIF(LastYearToPeriod IS NULL, 0, LastYearToPeriod),
		TotalLastYearStandard = IIF(TotalLastYearStandard IS NULL, 0, TotalLastYearStandard),
		TotalLastYearPresentationJournals = IIF(TotalLastYearPresentationJournals IS NULL, 0, TotalLastYearPresentationJournals),
		TotalLastYear = IIF(TotalLastYear IS NULL, 0, TotalLastYear),
		BudgetCurrentPeriod = IIF(BudgetCurrentPeriod IS NULL, 0, BudgetCurrentPeriod),
		BudgetYearToPeriod = IIF(BudgetYearToPeriod IS NULL, 0, BudgetYearToPeriod),
		BudgetLastYearTotal = IIF(BudgetLastYearTotal IS NULL, 0, BudgetLastYearTotal),
		TotalYearBudget = IIF(TotalYearBudget IS NULL, 0, TotalYearBudget)
	WHERE AccountType = 'TTL'

	--------------------------------------------------------------------------------------------
	-- P&L Account Signs 
	--------------------------------------------------------------------------------------------

	IF @ReportType = 'PNL'
	BEGIN
		UPDATE #PL SET
			CurrentPeriodStandard = CurrentPeriodStandard * -1,
			CurrentPeriodPresentationJournals = CurrentPeriodPresentationJournals * -1,
			CurrentPeriod = CurrentPeriod * -1,
			YearToPeriodStandard = YearToPeriodStandard * -1,
			YearToPeriodPresentationJournals = YearToPeriodPresentationJournals * -1,
			YearToPeriod = YearToPeriod * -1,
			LastYearToPeriodStandard = LastYearToPeriodStandard * -1,
			LastYearToPeriodPresentationJournals = LastYearToPeriodPresentationJournals * -1,
			LastYearToPeriod = LastYearToPeriod * -1,
			PeriodLastYearStandard = PeriodLastYearStandard * -1,
			PeriodLastYearPresentationJournals = PeriodLastYearPresentationJournals * -1,
			PeriodLastYear = PeriodLastYear * -1,
			BudgetCurrentPeriod = BudgetCurrentPeriod * -1,
			BudgetYearToPeriod = BudgetYearToPeriod * -1,
			BudgetLastYearTotal = BudgetLastYearTotal * -1,
			TotalYearBudget = TotalYearBudget * -1,
			TotalLastYearStandard = TotalLastYearStandard * -1,
			TotalLastYearPresentationJournals = TotalLastYearPresentationJournals * -1,
			TotalLastYear = TotalLastYear * -1
	END ELSE 
	IF @ReportType = 'BSH'
	BEGIN
		UPDATE #PL SET CurrentPeriodStandard = CurrentPeriodStandard * -1, CurrentPeriodPresentationJournals = CurrentPeriodPresentationJournals * -1, CurrentPeriod = CurrentPeriod * -1, YearToPeriodStandard = YearToPeriodStandard * -1, YearToPeriodPresentationJournals = YearToPeriodPresentationJournals * -1, YearToPeriod = YearToPeriod * -1
		WHERE DebitCredit = 'CR'	

		DELETE FROM #PL WHERE #PL.SectionType IN ('TS', 'OV', 'AP')
	END
	ELSE IF @ReportType = 'TBS'
	BEGIN
		UPDATE #PL SET CurrentPeriodStandard = CurrentPeriodStandard * -1, CurrentPeriodPresentationJournals = CurrentPeriodPresentationJournals * -1, CurrentPeriod = CurrentPeriod * -1
			, YearToPeriodStandard = YearToPeriodStandard * -1, YearToPeriodPresentationJournals = YearToPeriodPresentationJournals * -1, YearToPeriod = YearToPeriod * -1
			, LastYearToPeriodStandard = LastYearToPeriodStandard * -1, LastYearToPeriodPresentationJournals = LastYearToPeriodPresentationJournals * -1, LastYearToPeriod = LastYearToPeriod * -1
			, PeriodLastYearStandard = PeriodLastYearStandard * -1, PeriodLastYearPresentationJournals = PeriodLastYearPresentationJournals * -1, PeriodLastYear = PeriodLastYear * -1, BudgetCurrentPeriod = BudgetCurrentPeriod * -1, BudgetYearToPeriod = BudgetYearToPeriod * -1
			, BudgetLastYearTotal = BudgetLastYearTotal * -1
		WHERE #PL.SectionType IN ('TS', 'OV', 'AP')

		UPDATE #PL SET CurrentPeriodStandard = CurrentPeriodStandard * -1, CurrentPeriodPresentationJournals = CurrentPeriodPresentationJournals * -1, CurrentPeriod = CurrentPeriod * -1, YearToPeriodStandard = YearToPeriodStandard * -1, YearToPeriodPresentationJournals = YearToPeriodPresentationJournals * -1, YearToPeriod = YearToPeriod * -1
		WHERE #PL.SectionType IN ('OE', 'AS', 'LI')

		UPDATE #PL SET
			CurrentDebit = IIF(CurrentPeriod < 0, CurrentPeriod * -1, CurrentDebit),
			CurrentCredit = IIF(CurrentPeriod > 0, CurrentPeriod, CurrentCredit),
			CurrentStandard = -CurrentPeriodStandard,
			CurrentPresentationJournals = -CurrentPeriodPresentationJournals,
			ClosingDebit = IIF(YearToPeriod < 0, YearToPeriod * -1, ClosingDebit),
			ClosingCredit = IIF(YearToPeriod > 0, YearToPeriod, ClosingCredit),
			ClosingStandard = -YearToPeriodStandard,
			ClosingPresentationJournals = -YearToPeriodPresentationJournals
	END
END
IF @Language = 'ZH-CN'
BEGIN
	UPDATE #PL SET LastYearToPeriodStandard = 0, LastYearToPeriodPresentationJournals = 0, LastYearToPeriod = 0 WHERE AccountType = 'P&L'

	IF @PLAppropriationAccount <> ''
	BEGIN
		--UPDATE (Opening Balance Year) Retained Earning Account 
		UPDATE #PL SET LastYearToPeriodStandard = ISNULL(LastYearToPeriodStandard, 0) - Sums.Standard,
			LastYearToPeriodPresentationJournals = ISNULL(LastYearToPeriodPresentationJournals, 0) - (Sums.Total - Sums.Standard),
			LastYearToPeriod = ISNULL(LastYearToPeriod, 0) - Sums.Total
			FROM (
				SELECT 
					SUM(IIF(AccGLAggregate.AA_TransactionCategory = '', CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4)), 0)) Standard,
					SUM(CAST(AccGLAggregate.AA_Amount AS DECIMAL(28,4))) Total 
				FROM 
					dbo.AccGLAggregate
					INNER JOIN dbo.AccGLHeader ON AA_AG = AG_PK
					INNER JOIN #Branch ON AccGLAggregate.AA_GB = #Branch.GBPK
					INNER JOIN #Department ON AccGLAggregate.AA_GE = #Department.GEPK
						AND AG_AccountType = 'P&L'
						AND AccGLAggregate.AA_GC = @CompanyPK AND AA_Period < @PeriodCurrentYearBegin
						AND (AccGLAggregate.AA_TransactionCategory IN (SELECT value from #PRESENTATIONCATEGORIES) OR AccGLAggregate.AA_TransactionCategory = '')
				 ) Sums
			WHERE #PL.GLAccountNum = @PLAppropriationAccount
	END

	INSERT INTO #PLConsol (AccountNumber, AccountName, LastYearToPeriodStandard, LastYearToPeriodPresentationJournals, LastYearToPeriod, CurrentPeriodStandard, CurrentPeriodPresentationJournals, CurrentPeriod, CurrentYearMovement, YearToPeriodStandard, YearToPeriodPresentationJournals, YearToPeriod, AccountNumberForSequence, PrintSequence)
		SELECT LEFT(AccountNumber, 4) AS AccountNumber, AccountName,
			SUM(LastYearToPeriodStandard),
			SUM(LastYearToPeriodPresentationJournals),
			SUM(LastYearToPeriod),
			SUM(CurrentPeriodStandard),
			SUM(CurrentPeriodPresentationJournals),
			SUM(CurrentPeriod),
			SUM(CurrentYearMovement),
			SUM(YearToPeriodStandard),
			SUM(YearToPeriodPresentationJournals),
			SUM(YearToPeriod),
			MAX(AccountNumberForSequence),
			MAX(PrintSequence)
		FROM #PL GROUP BY LEFT(AccountNumber, 4), AccountName
		ORDER BY AccountNumber

	UPDATE #PLConsol SET
		CurrentDebit = IIF(CurrentPeriod < 0, CurrentPeriod * -1, CurrentDebit),
		CurrentCredit = IIF(CurrentPeriod > 0, CurrentPeriod, CurrentCredit),
		CurrentStandard = -CurrentPeriodStandard,
		CurrentPresentationJournals = -CurrentPeriodPresentationJournals,
		ClosingDebit = IIF(YearToPeriod < 0, YearToPeriod * -1, ClosingDebit),
		ClosingCredit = IIF(YearToPeriod > 0, YearToPeriod, ClosingCredit),
		ClosingStandard = -YearToPeriodStandard,
		ClosingPresentationJournals = -YearToPeriodPresentationJournals,
		CurrentYearMovementDebit = IIF(CurrentYearMovement < 0, CurrentYearMovement * -1, CurrentYearMovementDebit),
		CurrentYearMovementCredit = IIF(CurrentYearMovement > 0, CurrentYearMovement, CurrentYearMovementCredit),
		LastYearToPeriodDebit = IIF(LastYearToPeriod < 0, LastYearToPeriod * -1, LastYearToPeriodDebit),
		LastYearToPeriodCredit = IIF(LastYearToPeriod > 0, LastYearToPeriod, LastYearToPeriodCredit)

	UPDATE #PLConsol SET
		CurrentDebitForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE CurrentDebit
		END,
		CurrentCreditForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE CurrentCredit
		END,
		CurrentStandardForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE CurrentStandard
		END,
		CurrentPresentationJournalsForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE CurrentPresentationJournals
		END,
		ClosingDebitForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE ClosingDebit
		END,
		ClosingCreditForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE ClosingCredit
		END,
		ClosingStandardForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE ClosingStandard
		END,
		ClosingPresentationJournalsForCalculateTotal = 
		CASE
			WHEN AccountType = 'NTE'
			THEN 0
			ELSE ClosingPresentationJournals
		END

	SELECT * FROM #PLConsol ORDER BY PrintSequence, AccountNumber
END
ELSE
BEGIN
	IF @RollUp <> '0' AND @RollUp <> '' AND @TSGroupBy = ''
	BEGIN
		
		--------------------------------------------------------------------------------------------
		-- Apply Roll Up
		--------------------------------------------------------------------------------------------

		SET @RollUpLevel = CAST(@RollUp as int)
		SET @AccountNumber = LTRIM(RTRIM((SELECT TOP 1 AccountNumber FROM #PL)))

		IF @AccountNumber <> ''
		BEGIN
			SET @FirstRollUpLevelPosition = CHARINDEX('.', @AccountNumber)
			IF @FirstRollUpLevelPosition <> 0
			BEGIN
				SET @SecondRollUpLevelPosition = CHARINDEX('.', @AccountNumber, @FirstRollUpLevelPosition + 1)
			END

			IF @SecondRollUpLevelPosition <> 0
			BEGIN
				SET @ThirdRollUpLevelPosition = CHARINDEX('.', @AccountNumber, @SecondRollUpLevelPosition + 1)
			END

			IF @RollUpLevel = 1
			BEGIN
				SET @RollUpLevel = @FirstRollUpLevelPosition
			END
			ELSE IF @RollUpLevel = 2
			BEGIN
				SET @RollUpLevel = @SecondRollUpLevelPosition
			END
			ELSE IF @RollUpLevel = 3
			BEGIN
				SET @RollUpLevel = @ThirdRollUpLevelPosition
			END
			
			SET @TempStr = REPLICATE('0', LEN(@AccountNumber))

			IF @FirstRollUpLevelPosition <> 0
			BEGIN
				SET @TempStr = STUFF(@TempStr, @FirstRollUpLevelPosition, 1, '.')
			END

			IF @SecondRollUpLevelPosition <> 0
			BEGIN
				SET @TempStr = STUFF(@TempStr, @SecondRollUpLevelPosition, 1, '.')
			END

			IF @ThirdRollUpLevelPosition <> 0
			BEGIN
				SET @TempStr = STUFF(@TempStr, @ThirdRollUpLevelPosition, 1, '.')
			END

			SET @TempStr = SUBSTRING(@TempStr, @RollUpLevel + 1, LEN(@TempStr))

			UPDATE #PL SET CanRollUp = (SELECT COUNT(AG_AccountNum) FROM dbo.AccGLHeader
				WHERE AG_AccountNum = LEFT(#PL.AccountNumber, @RollUpLevel) + @TempStr)
			WHERE #PL.AccountType <> 'TTL'

			UPDATE #PL SET CanRollUp = '0' WHERE #PL.AccountType = 'TTL'
			INSERT INTO #PLConsol (AccountNumber, CurrentPeriodStandard, CurrentPeriodPresentationJournals, CurrentPeriod, YearToPeriodStandard, YearToPeriodPresentationJournals, YearToPeriod, PeriodLastYearStandard, PeriodLastYearPresentationJournals, PeriodLastYear, LastYearToPeriodStandard, LastYearToPeriodPresentationJournals, LastYearToPeriod, TotalLastYearStandard, TotalLastYearPresentationJournals, TotalLastYear, BudgetCurrentPeriod, BudgetYearToPeriod, TotalYearBudget, AccountNumberForSequence, PrintSequence)
				SELECT LEFT(AccountNumber, @RollUpLevel) AS AccountNumber,
					SUM(CurrentPeriodStandard),
					SUM(CurrentPeriodPresentationJournals),
					SUM(CurrentPeriod),
					SUM(YearToPeriodStandard),
					SUM(YearToPeriodPresentationJournals),
					SUM(YearToPeriod),
					SUM(PeriodLastYearStandard),
					SUM(PeriodLastYearPresentationJournals),
					SUM(PeriodLastYear),
					SUM(LastYearToPeriodStandard),
					SUM(LastYearToPeriodPresentationJournals),
					SUM(LastYearToPeriod),
					SUM(TotalLastYearStandard),
					SUM(TotalLastYearPresentationJournals),
					SUM(TotalLastYear),
					SUM(BudgetCurrentPeriod),
					SUM(BudgetYearToPeriod),
					SUM(TotalYearBudget),
					MAX(AccountNumberForSequence), 
					MAX(PrintSequence)
				FROM #PL WHERE #PL.CanRollUp <> '0' GROUP BY LEFT(AccountNumber, @RollUpLevel)

			UPDATE #PLConsol SET AccountNumber = (SELECT TOP 1 AG_AccountNum FROM dbo.AccGLHeader 
				WHERE LEFT(AG_AccountNum, @RollUpLevel) = #PLConsol.AccountNumber ORDER BY AG_AccountNum)

			UPDATE #PLConsol SET AccountName =DataSource.AG_Description, AccountType = DataSource.AG_AccountType, Units = DataSource.AG_StatisticalUnits, SectionType = DataSource.AG_Column, DebitCredit = DataSource.AG_DebitCredit
			FROM (
				SELECT	AG_AccountNum,
					AG_Description,
					AG_AccountType,
					AG_StatisticalUnits,
					AG_Column,
					AG_DebitCredit
				FROM dbo.AccGLHeader
			) AS DataSource
			WHERE DataSource.AG_AccountNum = #PLConsol.AccountNumber

			INSERT INTO #PLConsol (AccountNumber, AccountName, AccountType, Units, SectionType, CurrentPeriodStandard, CurrentPeriodPresentationJournals, CurrentPeriod, YearToPeriodStandard, YearToPeriodPresentationJournals, YearToPeriod, PeriodLastYearStandard, PeriodLastYearPresentationJournals, PeriodLastYear, LastYearToPeriodStandard, LastYearToPeriodPresentationJournals, LastYearToPeriod, TotalLastYearStandard, TotalLastYearPresentationJournals, TotalLastYear, BudgetCurrentPeriod, BudgetYearToPeriod, TotalYearBudget, AccountNumberForSequence, PrintSequence, DebitCredit)
				SELECT AccountNumber,
					AccountName,
					AccountType,
					Units,
					SectionType,
					CurrentPeriodStandard,
					CurrentPeriodPresentationJournals,
					CurrentPeriod,
					YearToPeriodStandard,
					YearToPeriodPresentationJournals,
					YearToPeriod,
					PeriodLastYearStandard,
					PeriodLastYearPresentationJournals,
					PeriodLastYear,
					LastYearToPeriodStandard,
					LastYearToPeriodPresentationJournals,
					LastYearToPeriod,
					TotalLastYearStandard,
					TotalLastYearPresentationJournals,
					TotalLastYear,
					BudgetCurrentPeriod,
					BudgetYearToPeriod,
					TotalYearBudget,
					AccountNumberForSequence, 
					PrintSequence,
					DebitCredit
				FROM #PL WHERE #PL.CanRollUp = '0' AND 
					NOT EXISTS(select 1 from #PLConsol where LEFT(#PL.AccountNumber, @RollUpLevel) = LEFT(#PLConsol.AccountNumber, @RollUpLevel))

			IF @Nature = 'Y' AND @ReportType = 'PNL'
			BEGIN
				UPDATE #PLConsol SET
					CurrentPeriodStandard = -1 * CurrentPeriodStandard, 
					CurrentPeriodPresentationJournals = -1 * CurrentPeriodPresentationJournals, 
					CurrentPeriod = -1 * CurrentPeriod,
					YearToPeriodStandard = -1 * YearToPeriodStandard, 
					YearToPeriodPresentationJournals = -1 * YearToPeriodPresentationJournals ,
					YearToPeriod = -1 * YearToPeriod,
					PeriodLastYearStandard = -1 * PeriodLastYearStandard, 
					PeriodLastYearPresentationJournals = -1 * PeriodLastYearPresentationJournals, 
					PeriodLastYear = -1 * PeriodLastYear,
					LastYearToPeriodStandard = -1 * LastYearToPeriodStandard, 
					LastYearToPeriodPresentationJournals = -1 * LastYearToPeriodPresentationJournals, 
					LastYearToPeriod = -1 * LastYearToPeriod,
					TotalLastYearStandard = -1 * TotalLastYearStandard, 
					TotalLastYearPresentationJournals = -1 * TotalLastYearPresentationJournals, 
					TotalLastYear = -1 * TotalLastYear, 
					BudgetCurrentPeriod = -1 * BudgetCurrentPeriod,
					BudgetYearToPeriod = -1 * BudgetYearToPeriod,
					TotalYearBudget = -1 * TotalYearBudget
				WHERE DebitCredit = 'DR' 
			END

			UPDATE #PLConsol SET
				CurrentDebitForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE CurrentDebit
				END,
				CurrentCreditForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE CurrentCredit
				END,
				CurrentStandardForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE CurrentStandard
				END,
				CurrentPresentationJournalsForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE CurrentPresentationJournals
				END,
				ClosingDebitForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE ClosingDebit
				END,
				ClosingCreditForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE ClosingCredit
				END,
				ClosingStandardForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE ClosingStandard
				END,
				ClosingPresentationJournalsForCalculateTotal = 
				CASE
					WHEN AccountType = 'NTE'
					THEN 0
					ELSE ClosingPresentationJournals
				END

			SELECT * FROM #PLConsol ORDER BY PrintSequence, AccountNumber
		END
	END
	ELSE IF @TSGroupBy = 'Branch' AND @SplitDebitCredit = 'Y'
	BEGIN
		SELECT 
			ISNULL(Debit.BranchCode, Credit.BranchCode) AS BranchCode,

			ISNULL(CurrentPeriodDebitStandard, 0) + ISNULL(CurrentPeriodCreditStandard, 0) AS CurrentPeriodStandard,
			ISNULL(CurrentPeriodDebitPresentationJournals, 0) + ISNULL(CurrentPeriodCreditPresentationJournals, 0) AS CurrentPeriodPresentationJournals,
			ISNULL(CurrentPeriodDebit, 0) + ISNULL(CurrentPeriodCredit, 0) AS CurrentPeriod,
			ISNULL(YearToPeriodDebitStandard, 0) + ISNULL(YearToPeriodCreditStandard, 0) AS YearToPeriodStandard,
			ISNULL(YearToPeriodDebitPresentationJournals, 0) + ISNULL(YearToPeriodCreditPresentationJournals, 0) AS YearToPeriodPresentationJournals,
			ISNULL(YearToPeriodDebit, 0) + ISNULL(YearToPeriodCredit, 0) AS YearToPeriod,
			ISNULL(PeriodLastYearDebitStandard, 0) + ISNULL(PeriodLastYearCreditStandard, 0) AS PeriodLastYearStandard,
			ISNULL(PeriodLastYearDebitPresentationJournals, 0) + ISNULL(PeriodLastYearCreditPresentationJournals, 0) AS PeriodLastYearPresentationJournals,
			ISNULL(PeriodLastYearDebit, 0) + ISNULL(PeriodLastYearCredit, 0) AS PeriodLastYear,
			ISNULL(LastYearToPeriodDebitStandard, 0) + ISNULL(LastYearToPeriodCreditStandard, 0) AS LastYearToPeriodStandard,
			ISNULL(LastYearToPeriodDebitPresentationJournals, 0) + ISNULL(LastYearToPeriodCreditPresentationJournals, 0) AS LastYearToPeriodPresentationJournals,
			ISNULL(LastYearToPeriodDebit, 0) + ISNULL(LastYearToPeriodCredit, 0) AS LastYearToPeriod,
			ISNULL(TotalLastYearDebitStandard, 0) + ISNULL(TotalLastYearCreditStandard, 0) AS TotalLastYearStandard,
			ISNULL(TotalLastYearDebitPresentationJournals, 0) + ISNULL(TotalLastYearCreditPresentationJournals, 0) AS TotalLastYearPresentationJournals,
			ISNULL(TotalLastYearDebit, 0) + ISNULL(TotalLastYearCredit, 0) AS TotalLastYear,
			ISNULL(BudgetCurrentPeriodDebit, 0) + ISNULL(BudgetCurrentPeriodCredit, 0) AS BudgetCurrentPeriod,
			ISNULL(BudgetYearToPeriodDebit, 0) + ISNULL(BudgetYearToPeriodCredit, 0) AS BudgetYearToPeriod,
			ISNULL(BudgetLastYearTotalDebit, 0) + ISNULL(BudgetLastYearTotalCredit, 0) AS BudgetLastYearTotal,
			ISNULL(TotalYearBudgetDebit, 0) + ISNULL(TotalYearBudgetCredit, 0) AS TotalYearBudget,

			CurrentPeriodDebitStandard,
			CurrentPeriodDebitPresentationJournals,
			CurrentPeriodDebit,
			YearToPeriodDebitStandard,
			YearToPeriodDebitPresentationJournals,
			YearToPeriodDebit,
			PeriodLastYearDebitStandard,
			PeriodLastYearDebitPresentationJournals,
			PeriodLastYearDebit,
			LastYearToPeriodDebitStandard,
			LastYearToPeriodDebitPresentationJournals,
			LastYearToPeriodDebit,
			TotalLastYearDebitStandard,
			TotalLastYearDebitPresentationJournals,
			TotalLastYearDebit,
			BudgetCurrentPeriodDebit,
			BudgetYearToPeriodDebit,
			BudgetLastYearTotalDebit,
			TotalYearBudgetDebit,

			CurrentPeriodCreditStandard,
			CurrentPeriodCreditPresentationJournals,
			CurrentPeriodCredit,
			YearToPeriodCreditStandard,
			YearToPeriodCreditPresentationJournals,
			YearToPeriodCredit,
			PeriodLastYearCreditStandard,
			PeriodLastYearCreditPresentationJournals,
			PeriodLastYearCredit,
			LastYearToPeriodCreditStandard,
			LastYearToPeriodCreditPresentationJournals,
			LastYearToPeriodCredit,
			TotalLastYearCreditStandard,
			TotalLastYearCreditPresentationJournals,
			TotalLastYearCredit,
			BudgetCurrentPeriodCredit,
			BudgetYearToPeriodCredit,
			BudgetLastYearTotalCredit,
			TotalYearBudgetCredit
		FROM
			(SELECT
				BranchCode,
				SUM(CurrentPeriodStandard)			AS CurrentPeriodDebitStandard,
				SUM(CurrentPeriodPresentationJournals)		AS CurrentPeriodDebitPresentationJournals,
				SUM(CurrentPeriod)				AS CurrentPeriodDebit,
				SUM(YearToPeriodStandard)			AS YearToPeriodDebitStandard,
				SUM(YearToPeriodPresentationJournals)		AS YearToPeriodDebitPresentationJournals,
				SUM(YearToPeriod)				AS YearToPeriodDebit,
				SUM(PeriodLastYearStandard)			AS PeriodLastYearDebitStandard,
				SUM(PeriodLastYearPresentationJournals)		AS PeriodLastYearDebitPresentationJournals,
				SUM(PeriodLastYear)				AS PeriodLastYearDebit,
				SUM(LastYearToPeriodStandard)			AS LastYearToPeriodDebitStandard,
				SUM(LastYearToPeriodPresentationJournals)	AS LastYearToPeriodDebitPresentationJournals,
				SUM(LastYearToPeriod)				AS LastYearToPeriodDebit,
				SUM(TotalLastYearStandard)			AS TotalLastYearDebitStandard,
				SUM(TotalLastYearPresentationJournals)		AS TotalLastYearDebitPresentationJournals,
				SUM(TotalLastYear)				AS TotalLastYearDebit,
				SUM(BudgetCurrentPeriod)			AS BudgetCurrentPeriodDebit,
				SUM(BudgetYearToPeriod)				AS BudgetYearToPeriodDebit,
				SUM(BudgetLastYearTotal)			AS BudgetLastYearTotalDebit,
				SUM(TotalYearBudget)				AS TotalYearBudgetDebit
			FROM
				#PL
			WHERE 
				DebitCredit = 'DR' AND AccountType <> 'NTE'
			GROUP BY 
				BranchCode
			) AS Debit

			FULL JOIN 
				(SELECT 
					BranchCode,
					SUM(CurrentPeriodStandard)			AS CurrentPeriodCreditStandard,
					SUM(CurrentPeriodPresentationJournals)		AS CurrentPeriodCreditPresentationJournals,
					SUM(CurrentPeriod)				AS CurrentPeriodCredit,
					SUM(YearToPeriodStandard)			AS YearToPeriodCreditStandard,
					SUM(YearToPeriodPresentationJournals)		AS YearToPeriodCreditPresentationJournals,
					SUM(YearToPeriod)				AS YearToPeriodCredit,
					SUM(PeriodLastYearStandard)			AS PeriodLastYearCreditStandard,
					SUM(PeriodLastYearPresentationJournals)		AS PeriodLastYearCreditPresentationJournals,
					SUM(PeriodLastYear)				AS PeriodLastYearCredit,
					SUM(LastYearToPeriodStandard)			AS LastYearToPeriodCreditStandard,
					SUM(LastYearToPeriodPresentationJournals)	AS LastYearToPeriodCreditPresentationJournals,
					SUM(LastYearToPeriod)				AS LastYearToPeriodCredit,
					SUM(TotalLastYearStandard)			AS TotalLastYearCreditStandard,
					SUM(TotalLastYearPresentationJournals)		AS TotalLastYearCreditPresentationJournals,
					SUM(TotalLastYear)				AS TotalLastYearCredit,
					SUM(BudgetCurrentPeriod)			AS BudgetCurrentPeriodCredit,
					SUM(BudgetYearToPeriod)				AS BudgetYearToPeriodCredit,
					SUM(BudgetLastYearTotal)			AS BudgetLastYearTotalCredit,
					SUM(TotalYearBudget)				AS TotalYearBudgetCredit
				FROM
					#PL
				WHERE 
					DebitCredit = 'CR' AND AccountType <> 'NTE'
				GROUP BY 
					BranchCode
				) AS Credit ON Credit.BranchCode = Debit.BranchCode
		ORDER BY
			BranchCode
	END
	ELSE IF @TSGroupBy = 'Department' AND @SplitDebitCredit = 'Y'
	BEGIN
		SELECT 
			ISNULL(Debit.DepartmentCode, Credit.DepartmentCode) AS DepartmentCode,
		
			ISNULL(CurrentPeriodDebitStandard, 0) + ISNULL(CurrentPeriodCreditStandard, 0) AS CurrentPeriodStandard,
			ISNULL(CurrentPeriodDebitPresentationJournals, 0) + ISNULL(CurrentPeriodCreditPresentationJournals, 0) AS CurrentPeriodPresentationJournals,
			ISNULL(CurrentPeriodDebit, 0) + ISNULL(CurrentPeriodCredit, 0) AS CurrentPeriod,
			ISNULL(YearToPeriodDebitStandard, 0) + ISNULL(YearToPeriodCreditStandard, 0) AS YearToPeriodStandard,
			ISNULL(YearToPeriodDebitPresentationJournals, 0) + ISNULL(YearToPeriodCreditPresentationJournals, 0) AS YearToPeriodPresentationJournals,
			ISNULL(YearToPeriodDebit, 0) + ISNULL(YearToPeriodCredit, 0) AS YearToPeriod,
			ISNULL(PeriodLastYearDebitStandard, 0) + ISNULL(PeriodLastYearCreditStandard, 0) AS PeriodLastYearStandard,
			ISNULL(PeriodLastYearDebitPresentationJournals, 0) + ISNULL(PeriodLastYearCreditPresentationJournals, 0) AS PeriodLastYearPresentationJournals,
			ISNULL(PeriodLastYearDebit, 0) + ISNULL(PeriodLastYearCredit, 0) AS PeriodLastYear,
			ISNULL(LastYearToPeriodDebitStandard, 0) + ISNULL(LastYearToPeriodCreditStandard, 0) AS LastYearToPeriodStandard,
			ISNULL(LastYearToPeriodDebitPresentationJournals, 0) + ISNULL(LastYearToPeriodCreditPresentationJournals, 0) AS LastYearToPeriodPresentationJournals,
			ISNULL(LastYearToPeriodDebit, 0) + ISNULL(LastYearToPeriodCredit, 0) AS LastYearToPeriod,
			ISNULL(TotalLastYearDebitStandard, 0) + ISNULL(TotalLastYearCreditStandard, 0) AS TotalLastYearStandard,
			ISNULL(TotalLastYearDebitPresentationJournals, 0) + ISNULL(TotalLastYearCreditPresentationJournals, 0) AS TotalLastYearPresentationJournals,
			ISNULL(TotalLastYearDebit, 0) + ISNULL(TotalLastYearCredit, 0) AS TotalLastYear,
			ISNULL(BudgetCurrentPeriodDebit, 0) + ISNULL(BudgetCurrentPeriodCredit, 0) AS BudgetCurrentPeriod,
			ISNULL(BudgetYearToPeriodDebit, 0) + ISNULL(BudgetYearToPeriodCredit, 0) AS BudgetYearToPeriod,
			ISNULL(BudgetLastYearTotalDebit, 0) + ISNULL(BudgetLastYearTotalCredit, 0) AS BudgetLastYearTotal,
			ISNULL(TotalYearBudgetDebit, 0) + ISNULL(TotalYearBudgetCredit, 0) AS TotalYearBudget,

			CurrentPeriodDebitStandard,
			CurrentPeriodDebitPresentationJournals,
			CurrentPeriodDebit,
			YearToPeriodDebitStandard,
			YearToPeriodDebitPresentationJournals,
			YearToPeriodDebit,
			PeriodLastYearDebitStandard,
			PeriodLastYearDebitPresentationJournals,
			PeriodLastYearDebit,
			LastYearToPeriodDebitStandard,
			LastYearToPeriodDebitPresentationJournals,
			LastYearToPeriodDebit,
			TotalLastYearDebitStandard,
			TotalLastYearDebitPresentationJournals,
			TotalLastYearDebit,
			BudgetCurrentPeriodDebit,
			BudgetYearToPeriodDebit,
			BudgetLastYearTotalDebit,
			TotalYearBudgetDebit,

			CurrentPeriodCreditStandard,
			CurrentPeriodCreditPresentationJournals,
			CurrentPeriodCredit,
			YearToPeriodCreditStandard,
			YearToPeriodCreditPresentationJournals,
			YearToPeriodCredit,
			PeriodLastYearCreditStandard,
			PeriodLastYearCreditPresentationJournals,
			PeriodLastYearCredit,
			LastYearToPeriodCreditStandard,
			LastYearToPeriodCreditPresentationJournals,
			LastYearToPeriodCredit,
			TotalLastYearCreditStandard,
			TotalLastYearCreditPresentationJournals,
			TotalLastYearCredit,
			BudgetCurrentPeriodCredit,
			BudgetYearToPeriodCredit,
			BudgetLastYearTotalCredit,
			TotalYearBudgetCredit
		FROM
			(SELECT
				DepartmentCode,
				SUM(CurrentPeriodStandard)			AS CurrentPeriodDebitStandard,
				SUM(CurrentPeriodPresentationJournals)		AS CurrentPeriodDebitPresentationJournals,
				SUM(CurrentPeriod)				AS CurrentPeriodDebit,
				SUM(YearToPeriodStandard)			AS YearToPeriodDebitStandard,
				SUM(YearToPeriodPresentationJournals)		AS YearToPeriodDebitPresentationJournals,
				SUM(YearToPeriod)				AS YearToPeriodDebit,
				SUM(PeriodLastYearStandard)			AS PeriodLastYearDebitStandard,
				SUM(PeriodLastYearPresentationJournals)		AS PeriodLastYearDebitPresentationJournals,
				SUM(PeriodLastYear)				AS PeriodLastYearDebit,
				SUM(LastYearToPeriodStandard)			AS LastYearToPeriodDebitStandard,
				SUM(LastYearToPeriodPresentationJournals)	AS LastYearToPeriodDebitPresentationJournals,
				SUM(LastYearToPeriod)				AS LastYearToPeriodDebit,
				SUM(TotalLastYearStandard)			AS TotalLastYearDebitStandard,
				SUM(TotalLastYearPresentationJournals)		AS TotalLastYearDebitPresentationJournals,
				SUM(TotalLastYear)				AS TotalLastYearDebit,
				SUM(BudgetCurrentPeriod)			AS BudgetCurrentPeriodDebit,
				SUM(BudgetYearToPeriod)				AS BudgetYearToPeriodDebit,
				SUM(BudgetLastYearTotal)			AS BudgetLastYearTotalDebit,
				SUM(TotalYearBudget)				AS TotalYearBudgetDebit
			FROM
				#PL
			WHERE 
				DebitCredit = 'DR' AND AccountType <> 'NTE'
			GROUP BY 
				DepartmentCode
			) AS Debit 

			FULL JOIN 
				(SELECT 
					DepartmentCode,
					SUM(CurrentPeriodStandard)			AS CurrentPeriodCreditStandard,
					SUM(CurrentPeriodPresentationJournals)		AS CurrentPeriodCreditPresentationJournals,
					SUM(CurrentPeriod)				AS CurrentPeriodCredit,
					SUM(YearToPeriodStandard)			AS YearToPeriodCreditStandard,
					SUM(YearToPeriodPresentationJournals)		AS YearToPeriodCreditPresentationJournals,
					SUM(YearToPeriod)				AS YearToPeriodCredit,
					SUM(PeriodLastYearStandard)			AS PeriodLastYearCreditStandard,
					SUM(PeriodLastYearPresentationJournals)		AS PeriodLastYearCreditPresentationJournals,
					SUM(PeriodLastYear)				AS PeriodLastYearCredit,
					SUM(LastYearToPeriodStandard)			AS LastYearToPeriodCreditStandard,
					SUM(LastYearToPeriodPresentationJournals)	AS LastYearToPeriodCreditPresentationJournals,
					SUM(LastYearToPeriod)				AS LastYearToPeriodCredit,
					SUM(TotalLastYearStandard)			AS TotalLastYearCreditStandard,
					SUM(TotalLastYearPresentationJournals)		AS TotalLastYearCreditPresentationJournals,
					SUM(TotalLastYear)				AS TotalLastYearCredit,
					SUM(BudgetCurrentPeriod)			AS BudgetCurrentPeriodCredit,
					SUM(BudgetYearToPeriod)				AS BudgetYearToPeriodCredit,
					SUM(BudgetLastYearTotal)			AS BudgetLastYearTotalCredit,
					SUM(TotalYearBudget)				AS TotalYearBudgetCredit
				FROM
					#PL
				WHERE 
					DebitCredit = 'CR' AND AccountType <> 'NTE'
				GROUP BY 
					DepartmentCode
				) AS Credit ON Credit.DepartmentCode = Debit.DepartmentCode
		ORDER BY
			DepartmentCode
	END
	ELSE IF @TSGroupBy = 'Mgt' AND @SplitDebitCredit = 'Y'
	BEGIN
		SELECT 
			ISNULL(Debit.BranchMgtCode, Credit.BranchMgtCode) AS BranchCode,

			ISNULL(CurrentPeriodDebitStandard, 0) + ISNULL(CurrentPeriodCreditStandard, 0) AS CurrentPeriodStandard,
			ISNULL(CurrentPeriodDebitPresentationJournals, 0) + ISNULL(CurrentPeriodCreditPresentationJournals, 0) AS CurrentPeriodPresentationJournals,
			ISNULL(CurrentPeriodDebit, 0) + ISNULL(CurrentPeriodCredit, 0) AS CurrentPeriod,
			ISNULL(YearToPeriodDebitStandard, 0) + ISNULL(YearToPeriodCreditStandard, 0) AS YearToPeriodStandard,
			ISNULL(YearToPeriodDebitPresentationJournals, 0) + ISNULL(YearToPeriodCreditPresentationJournals, 0) AS YearToPeriodPresentationJournals,
			ISNULL(YearToPeriodDebit, 0) + ISNULL(YearToPeriodCredit, 0) AS YearToPeriod,
			ISNULL(PeriodLastYearDebitStandard, 0) + ISNULL(PeriodLastYearCreditStandard, 0) AS PeriodLastYearStandard,
			ISNULL(PeriodLastYearDebitPresentationJournals, 0) + ISNULL(PeriodLastYearCreditPresentationJournals, 0) AS PeriodLastYearPresentationJournals,
			ISNULL(PeriodLastYearDebit, 0) + ISNULL(PeriodLastYearCredit, 0) AS PeriodLastYear,
			ISNULL(LastYearToPeriodDebitStandard, 0) + ISNULL(LastYearToPeriodCreditStandard, 0) AS LastYearToPeriodStandard,
			ISNULL(LastYearToPeriodDebitPresentationJournals, 0) + ISNULL(LastYearToPeriodCreditPresentationJournals, 0) AS LastYearToPeriodPresentationJournals,
			ISNULL(LastYearToPeriodDebit, 0) + ISNULL(LastYearToPeriodCredit, 0) AS LastYearToPeriod,
			ISNULL(TotalLastYearDebitStandard, 0) + ISNULL(TotalLastYearCreditStandard, 0) AS TotalLastYearStandard,
			ISNULL(TotalLastYearDebitPresentationJournals, 0) + ISNULL(TotalLastYearCreditPresentationJournals, 0) AS TotalLastYearPresentationJournals,
			ISNULL(TotalLastYearDebit, 0) + ISNULL(TotalLastYearCredit, 0) AS TotalLastYear,
			ISNULL(BudgetCurrentPeriodDebit, 0) + ISNULL(BudgetCurrentPeriodCredit, 0) AS BudgetCurrentPeriod,
			ISNULL(BudgetYearToPeriodDebit, 0) + ISNULL(BudgetYearToPeriodCredit, 0) AS BudgetYearToPeriod,
			ISNULL(BudgetLastYearTotalDebit, 0) + ISNULL(BudgetLastYearTotalCredit, 0) AS BudgetLastYearTotal,
			ISNULL(TotalYearBudgetDebit, 0) + ISNULL(TotalYearBudgetCredit, 0) AS TotalYearBudget,

			CurrentPeriodDebitStandard,
			CurrentPeriodDebitPresentationJournals,
			CurrentPeriodDebit,
			YearToPeriodDebitStandard,
			YearToPeriodDebitPresentationJournals,
			YearToPeriodDebit,
			PeriodLastYearDebitStandard,
			PeriodLastYearDebitPresentationJournals,
			PeriodLastYearDebit,
			LastYearToPeriodDebitStandard,
			LastYearToPeriodDebitPresentationJournals,
			LastYearToPeriodDebit,
			TotalLastYearDebitStandard,
			TotalLastYearDebitPresentationJournals,
			TotalLastYearDebit,
			BudgetCurrentPeriodDebit,
			BudgetYearToPeriodDebit,
			BudgetLastYearTotalDebit,
			TotalYearBudgetDebit,

			CurrentPeriodCreditStandard,
			CurrentPeriodCreditPresentationJournals,
			CurrentPeriodCredit,
			YearToPeriodCreditStandard,
			YearToPeriodCreditPresentationJournals,
			YearToPeriodCredit,
			PeriodLastYearCreditStandard,
			PeriodLastYearCreditPresentationJournals,
			PeriodLastYearCredit,
			LastYearToPeriodCreditStandard,
			LastYearToPeriodCreditPresentationJournals,
			LastYearToPeriodCredit,
			TotalLastYearCreditStandard,
			TotalLastYearCreditPresentationJournals,
			TotalLastYearCredit,
			BudgetCurrentPeriodCredit,
			BudgetYearToPeriodCredit,
			BudgetLastYearTotalCredit,
			TotalYearBudgetCredit,
			ISNULL(Debit.IsGroupedByMgtCode, Credit.IsGroupedByMgtCode) AS IsGroupedByMgtCode
		FROM
			(SELECT
				BranchMgtCode,
				SUM(CurrentPeriodStandard)			AS CurrentPeriodDebitStandard,
				SUM(CurrentPeriodPresentationJournals)		AS CurrentPeriodDebitPresentationJournals,
				SUM(CurrentPeriod)				AS CurrentPeriodDebit,
				SUM(YearToPeriodStandard)			AS YearToPeriodDebitStandard,
				SUM(YearToPeriodPresentationJournals)		AS YearToPeriodDebitPresentationJournals,
				SUM(YearToPeriod)				AS YearToPeriodDebit,
				SUM(PeriodLastYearStandard)			AS PeriodLastYearDebitStandard,
				SUM(PeriodLastYearPresentationJournals)		AS PeriodLastYearDebitPresentationJournals,
				SUM(PeriodLastYear)				AS PeriodLastYearDebit,
				SUM(LastYearToPeriodStandard)			AS LastYearToPeriodDebitStandard,
				SUM(LastYearToPeriodPresentationJournals)	AS LastYearToPeriodDebitPresentationJournals,
				SUM(LastYearToPeriod)				AS LastYearToPeriodDebit,
				SUM(TotalLastYearStandard)			AS TotalLastYearDebitStandard,
				SUM(TotalLastYearPresentationJournals)		AS TotalLastYearDebitPresentationJournals,
				SUM(TotalLastYear)				AS TotalLastYearDebit,
				SUM(BudgetCurrentPeriod)			AS BudgetCurrentPeriodDebit,
				SUM(BudgetYearToPeriod)				AS BudgetYearToPeriodDebit,
				SUM(BudgetLastYearTotal)			AS BudgetLastYearTotalDebit,
				SUM(TotalYearBudget)				AS TotalYearBudgetDebit,
				IsGroupedByMgtCode 
			FROM
				#PL
			WHERE 
				DebitCredit = 'DR' AND AccountType <> 'NTE'
			GROUP BY 
				BranchMgtCode, IsGroupedByMgtCode
			) AS Debit

			FULL JOIN 
				(SELECT 
					BranchMgtCode,
					SUM(CurrentPeriodStandard)			AS CurrentPeriodCreditStandard,
					SUM(CurrentPeriodPresentationJournals)		AS CurrentPeriodCreditPresentationJournals,
					SUM(CurrentPeriod)				AS CurrentPeriodCredit,
					SUM(YearToPeriodStandard)			AS YearToPeriodCreditStandard,
					SUM(YearToPeriodPresentationJournals)		AS YearToPeriodCreditPresentationJournals,
					SUM(YearToPeriod)				AS YearToPeriodCredit,
					SUM(PeriodLastYearStandard)			AS PeriodLastYearCreditStandard,
					SUM(PeriodLastYearPresentationJournals)		AS PeriodLastYearCreditPresentationJournals,
					SUM(PeriodLastYear)				AS PeriodLastYearCredit,
					SUM(LastYearToPeriodStandard)			AS LastYearToPeriodCreditStandard,
					SUM(LastYearToPeriodPresentationJournals)	AS LastYearToPeriodCreditPresentationJournals,
					SUM(LastYearToPeriod)				AS LastYearToPeriodCredit,
					SUM(TotalLastYearStandard)			AS TotalLastYearCreditStandard,
					SUM(TotalLastYearPresentationJournals)		AS TotalLastYearCreditPresentationJournals,
					SUM(TotalLastYear)				AS TotalLastYearCredit,
					SUM(BudgetCurrentPeriod)			AS BudgetCurrentPeriodCredit,
					SUM(BudgetYearToPeriod)				AS BudgetYearToPeriodCredit,
					SUM(BudgetLastYearTotal)			AS BudgetLastYearTotalCredit,
					SUM(TotalYearBudget)				AS TotalYearBudgetCredit,
					IsGroupedByMgtCode 
				FROM
					#PL
				WHERE 
					DebitCredit = 'CR' AND AccountType <> 'NTE'
				GROUP BY 
					BranchMgtCode, IsGroupedByMgtCode
				) AS Credit ON Credit.BranchMgtCode = Debit.BranchMgtCode AND Credit.IsGroupedByMgtCode = Debit.IsGroupedByMgtCode
		ORDER BY
			BranchCode
	END
	ELSE
	BEGIN
		IF @Nature = 'Y' AND  @ReportType = 'PNL'
			BEGIN
				UPDATE #PL SET
					CurrentPeriodStandard = -1 * CurrentPeriodStandard, 
					CurrentPeriodPresentationJournals = -1 * CurrentPeriodPresentationJournals, 
					CurrentPeriod = -1 * CurrentPeriod,
					YearToPeriodStandard = -1 * YearToPeriodStandard, 
					YearToPeriodPresentationJournals = -1 * YearToPeriodPresentationJournals, 
					YearToPeriod = -1 * YearToPeriod, 
					PeriodLastYearStandard = -1 * PeriodLastYearStandard, 
					PeriodLastYearPresentationJournals = -1 * PeriodLastYearPresentationJournals, 
					PeriodLastYear = -1 * PeriodLastYear, 
					LastYearToPeriodStandard = -1 * LastYearToPeriodStandard, 
					LastYearToPeriodPresentationJournals = -1 * LastYearToPeriodPresentationJournals, 
					LastYearToPeriod = -1 * LastYearToPeriod, 
					TotalLastYearStandard = -1 * TotalLastYearStandard, 
					TotalLastYearPresentationJournals = -1 * TotalLastYearPresentationJournals, 
					TotalLastYear = -1 * TotalLastYear, 
					BudgetCurrentPeriod = -1 * BudgetCurrentPeriod,
					BudgetYearToPeriod = -1 * BudgetYearToPeriod,
					TotalYearBudget = -1 * TotalYearBudget
				WHERE DebitCredit = 'DR'
			END

		UPDATE #PL SET
			CurrentDebitForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE CurrentDebit
			END,
			CurrentCreditForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE CurrentCredit
			END,
			CurrentStandardForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE CurrentStandard
			END,
			CurrentPresentationJournalsForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE CurrentPresentationJournals
			END,
			ClosingDebitForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE ClosingDebit
			END,
			ClosingCreditForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE ClosingCredit
			END,
			ClosingStandardForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE ClosingStandard
			END,
			ClosingPresentationJournalsForCalculateTotal = 
			CASE
				WHEN AccountType = 'NTE'
				THEN 0
				ELSE ClosingPresentationJournals
			END

		SELECT * FROM #PL ORDER BY AccountNumberForSequence
	END
END
