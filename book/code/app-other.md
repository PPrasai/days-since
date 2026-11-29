# app/javascript, app/jobs, app/mailers, app/models

Folders Rails creates for us. We have not put our own code in them yet.

### src/app/javascript/application.js
<!-- sha: d3f3d1b31962 -->

The JavaScript entry point. It loads Turbo (fast page changes without a full reload) and our Stimulus controllers. The importmap in `config/importmap.rb` says where those come from, so there is no build step.

### src/app/javascript/controllers/application.js
<!-- sha: b5836315bab7 -->

Starts Stimulus, the small JavaScript framework Rails uses, and makes it available to the other controllers. Generated. We do not edit it.

### src/app/javascript/controllers/hello_controller.js
<!-- sha: a85435d6127f -->

A sample Stimulus controller that Rails creates so you can see how they work. Nothing on our page uses it. We may delete it later.

### src/app/javascript/controllers/index.js
<!-- sha: a2d8f59d301f -->

Finds every `*_controller.js` file in this folder and registers it with Stimulus. Generated. We do not edit it.

### src/app/jobs/application_job.rb
<!-- sha: d51e12500752 -->

The parent of every background job we write. It is empty, apart from comments about retrying jobs. Real jobs arrive in Slice 1.

### src/app/mailers/application_mailer.rb
<!-- sha: 51b58ee6215d -->

The parent of every mailer. Days Since sends no email, so this file stays unused. It exists because Rails creates it.

### src/app/models/application_record.rb
<!-- sha: 12bf7d0eaefc -->

The parent of every database model. Each model we add later inherits from it. Nothing else lives here yet.

