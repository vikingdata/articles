3BInstalling Cloud Services on Test Environment
==============================

NOT DONE

First off, I am only going to list services that are 100% free, free below a certain amount
of usage or storage,
free by recreating the service with the same email, or in rare cases it is incredibly cheap
(like S3 and Aurora Serverless) if you make sure you don't use many services or use much storage. 
The point is you want to test or learn things
and often you may want to come back to it months later. You don't want to worry about
hidden expenses. Being required to give a credit card or something similar mostly is mostly a
 no no. 

_**by Mark Nielsen
Original Copyright November 2026**_

1. Database
   1. [Snowflake](#ds)
   1. MongoDB
   1. MariaDB
   2. cockroachdb
1. Setup AWS account
   1. Database + Storage
      1. Dynamo
      2. SimpleDB
      3. Aurora Serverless (free when not used)
      4. RedShift
      5. S3 (really cheap) 
   2. Cloud Trail Programming
      1. Glue (between dynamo, SimpleDB, and MySQL and MongoDB on EC2)
      1. Lambda (same as glue)
      1. security - Key Management, Security Hub, cloudtrail, * Storage -- Storage Gateway Other
      1. Route -- DNS
      1. Billing or admin - Organizations, control tower
      
2. Monitoring
   1. Grafana + Promethesus
   2. New Relic
   3. datadog
   4. pmm

1. GCP Free
   1. Cloud storage ; 5GB and traffic -- enough for testing Database
      1. Database
         1. Big Query
         1. pub/sub
         1. Server (same as ec2 in AWS)
            1. e2-micro VM instance
      1. Other
         1. firestore Programming
         1. secret manager Server
         1. Google Compute --- limited resources
1. MSSQL free
1. Oracle Free

1. Tools
   1. Confluence
   2. AI
      1. Claude
      2. Chatgpt

* * *
<a name=ds></a>Snowflake
-----
The snowflake trials are at 30 days or until your free credits run out. It doesn't appear to
be any limitation at destroying your account and creating a new one with the same email address.
If you are just using it for testing purposes, be honest, you could do this a lot. 

Links
* [Setup Snowflake free trail](https://signup.snowflake.3pcom/)