# Matrimonial App Engagement & Premium Conversion

[![From first interest to first reply to premium membership](https://readme-typing-svg.demolab.com?font=Fira+Code&size=18&duration=3200&pause=1500&color=87649B&width=640&height=32&lines=Where+do+first+interests+drop+off%3F;Do+members+who+get+a+reply+go+premium%3F)](#dashboard)

[Dashboard](#dashboard) · [Key findings](#key-findings) · [KPI definitions](#kpi-definitions) · [SQL business questions](#sql-business-questions) · [Reproduce the analysis](#reproduce-the-analysis)

On a matrimonial app, sending an interest is one member’s decision. Starting a conversation takes two. This project follows that gap from the first interest sent to the first reply received, then examines how early replies relate to a member’s first premium purchase.

**Tools** · Python and pandas for cleaning · MySQL 8.0 for analysis · Tableau for visualization  
**Dataset** · Six synthetic CSVs · April–September 2026 · UTC timestamps · INR payments

## Dashboard

[![Tableau dashboard showing four activation and purchase KPIs, the first-interest funnel, weekly reply rates, recipient activity, and premium conversion by early reply status](./Tableau/Dashboard_Image.png)](./Tableau/Dashboard_Image.png)

[Open the full-size dashboard image](./Tableau/Dashboard_Image.png) · [Download the packaged Tableau workbook](./Tableau/Product%20Funnel%20And%20Conversion%20Analysis.twbx)

## Key findings

| Product question | Finding |
|---|---|
| Where is the largest drop-off? | Of 12,305 members who sent a first interest, 4,606 had it accepted within seven days. That leaves **7,699 first interests (62.57%)** without an acceptance. Of the original group, 3,818 reached a first message and 2,537 reached a reply in that same thread and window. |
| Does recent recipient activity matter? | First interests sent to recipients active within the previous 24 hours had a **66.5% acceptance rate** and **39.9% reply rate**. For recipients last active more than seven days earlier, those rates were **23.7%** and **11.0%**. |
| Are early conversations associated with purchases? | Among members still unpaid at day 7, **448 of 2,523 (17.76%)** who received an early reply bought premium during days 8–30. Among members without an early reply, **710 of 16,740 (4.24%)** bought premium. The smaller group had fewer buyers but about **4.2× the conversion rate**. |

**Product decision to test.** Give new members a way to discover recently active, relevant profiles when sending their first interest. In a randomized test, measure whether more new members receive a reply within seven days. Monitor how many interests each recipient gets so an improvement for senders does not come at the cost of overwhelming active recipients. The dashboard shows an association between replies and purchases. A test would help establish whether a product change improves either outcome.

## KPI definitions

| Dashboard KPI | Result | Who or what is counted |
|---|---:|---|
| 30-day premium conversion | **12.41%** | 2,566 of 20,671 eligible signups made their first successful premium purchase within 30 days of signup. |
| First interest acceptance | **37.43%** | 4,606 of 12,305 eligible first-interest senders had their first interest accepted within seven days of sending it. |
| 7-day first reply rate | **14.38%** | 3,472 of 24,142 eligible new members received a first reply within seven days of signup. |
| Median time to first reply | **3.9 days** | Median elapsed time from signup to first reply among members who received a reply within those first seven days. |

A signup is eligible for a time-based KPI when the dataset covers its full observation window. This is why the seven-day reply KPI includes more signups than the 30-day purchase KPI. The funnel’s **2,537 replies** follow each sender’s first interest in one thread. The KPI’s **3,472 members** can qualify through any eligible conversation during their first week.

## Data and cleaning

| Table | What one row represents |
|---|---|
| `campaign_daily` | One day of ad impressions, clicks, and spend for a campaign and platform |
| `web_events` | One website action, such as a landing visit or store click |
| `store_daily` | One daily store report for a campaign and platform |
| `users` | One registered member and their signup and profile details |
| `app_events` | One in-app event, such as first open, signup, interest, acceptance, or message |
| `payments` | One payment attempt, including its order, status, amount, and any refund |

The cleaning notebook removes exact duplicates, standardizes text and dates, and checks keys across tables. It keeps anonymous first opens so the onboarding funnel includes people who never signed up. It also preserves failed payments and retries on the same order so payment recovery can be measured. Missing campaign spend stays blank because treating it as zero would understate acquisition cost.

Store reports contain daily totals. Website conversion and store conversion therefore use separate denominators. Within the app, member IDs, thread IDs, and timestamps establish the order of events.

[Raw CSVs](./Raw_Data/) · [Cleaning notebook](./Jupiter_Notebook/01_Matrimonial_Funnel_Data_Cleaning.ipynb) · [Cleaned CSVs](./Cleaned_Data/)

## SQL business questions

| Area | Questions covered in the SQL script |
|---|---|
| Acquisition · Q01–Q02 | Which campaigns acquire first-time buyers at the lowest cost? Where do visitors drop off on the website and in the app store? |
| Onboarding · Q03–Q04 | Which onboarding step loses the most members in seven days? How does sending a first interest vary by who manages the profile? |
| Conversations · Q05–Q06 | Where does a first interest stop progressing toward a two-way conversation? How many new members receive a reply, and how long do they wait? |
| Purchase timing · Q07–Q09 | How does purchase conversion vary by signup week at days 7, 14, and 30? How does later purchase differ by early reply status? Which engagement milestone did buyers reach before paying? |
| Revenue and recovery · Q10–Q11 | Which plans earn the most after refunds? How often does a failed first payment attempt recover within seven days? |
| Prioritization · Q12 | Under the script’s stated assumptions, which five-percentage-point improvement in a funnel step could yield the most additional buyers? |

[Table definitions and import instructions](./SQL/01_Create_Funnel_Tables.sql) · [All 12 business questions and queries](./SQL/02_Funnel_Business_Questions.sql)

## Reproduce the analysis

1. **Get the project.** Clone the repository and open its root folder in VS Code.

   ```bash
   git clone https://github.com/bhival/Matrimonial-App-Funnel-Analysis.git
   cd Matrimonial-App-Funnel-Analysis
   ```

2. **Clean the data.** Run the [Jupyter notebook](./Jupiter_Notebook/01_Matrimonial_Funnel_Data_Cleaning.ipynb) from top to bottom. It reads the six files in `Raw_Data/` and writes six cleaned copies to `Cleaned_Data/`. To start directly with SQL, use the cleaned CSVs included in the repository.
3. **Load MySQL.** Run the [schema script](./SQL/01_Create_Funnel_Tables.sql) in MySQL Workbench. In the `matrimonial_funnel` schema, use **Table Data Import Wizard → Use existing table** for each CSV. For example, load `payments_clean.csv` into `payments`.
4. **Check the import and run the queries.** Open the [business questions script](./SQL/02_Funnel_Business_Questions.sql), run its setup and row-count check, then execute Q01–Q12 individually.
5. **Explore the dashboard.** Download the [Tableau workbook](./Tableau/Product%20Funnel%20And%20Conversion%20Analysis.twbx) and open it in Tableau. The [dashboard preview](./Tableau/Dashboard_Image.png) is also available directly on GitHub.

**Author** · [Bhival Sahu](https://github.com/bhival)
