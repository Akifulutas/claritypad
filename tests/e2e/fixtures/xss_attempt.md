# Security Sanitization Check

<script>window.__xss = 1;</script>

<img src="favicon.svg" alt="probe" onerror="window.__xss = 2" />

<svg onload="window.__xss = 3"></svg>

[Blocked Link](javascript:window.__xss=4)

Normal **markdown** content renders safely.
