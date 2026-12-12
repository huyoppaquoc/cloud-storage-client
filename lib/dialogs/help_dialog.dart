import 'package:flutter/material.dart';

class HelpDialog extends StatelessWidget {
  const HelpDialog({super.key});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.help_outline, color: Color(0xFF3157D5)),
          SizedBox(width: 10),
          Text('CloudShelf help'),
        ],
      ),
      content: SizedBox(
        width: 580,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.65,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                _HelpSection(
                  title: 'Google Drive',
                  icon: Icons.add_to_drive_rounded,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'In Google Cloud Console, enable the Google Drive API, '
                          'configure the OAuth consent screen, and create an OAuth '
                          'client with application type Desktop app.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'Enter that OAuth client ID once in Provider settings. '
                          'The same client ID works for every Google account; '
                          'you do not need a separate ID per account.',
                    ),
                    _HelpStep(
                      number: '3',
                      text:
                          'Select Google Drive, choose Continue with Google, then '
                          'sign in and approve access in your browser. If the '
                          'consent screen is in Testing, add each account as a '
                          'test user in Google Cloud Console.',
                    ),
                    _HelpStep(
                      number: '4',
                      text:
                          'Use the account dropdown to switch drives. Select '
                          'Add Google Drive account to connect another account. '
                          'Removing an account clears its saved session from this '
                          'device only.',
                    ),
                    _HelpStep(
                      number: '5',
                      text:
                          'Alternatively, select Use service account and choose '
                          'its JSON key file. Share the Drive files or folders '
                          'with the service account email first. Service accounts '
                          'can browse and download shared files, but cannot upload.',
                    ),
                  ],
                ),
                SizedBox(height: 20),
                _HelpSection(
                  title: 'S3-compatible storage',
                  icon: Icons.cloud_queue_rounded,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'Open Provider settings and enter an account name, '
                          'region, bucket, access key ID, and secret access key. '
                          'Leave the custom endpoint blank for Amazon S3, or '
                          'enter an S3-compatible provider endpoint. Enter a '
                          'session token when using temporary credentials.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'The IAM identity needs s3:ListBucket on the bucket and '
                          's3:GetObject / s3:PutObject on its objects. Prefer '
                          'least-privilege credentials.',
                    ),
                    _HelpStep(
                      number: '3',
                      text:
                          'After saving, use the account dropdown to switch S3 '
                          'profiles. Select Add S3 account to add another profile. '
                          'Removing one deletes its saved credentials from this '
                          'device.',
                    ),
                  ],
                ),
                SizedBox(height: 20),
                _HelpSection(
                  title: 'Browse and transfer files',
                  icon: Icons.folder_open_outlined,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'Choose a connected provider. Open a folder to browse '
                          'inside it, use the back arrow to go up, or search the '
                          'current folder. Google Drive shortcuts open their '
                          'target files or folders.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'Choose Upload file to send a file to the open folder. '
                          'Choose the download icon on a file and select a local '
                          'folder to save it. Upload is unavailable when using a '
                          'Google service account.',
                    ),
                  ],
                ),
                SizedBox(height: 16),
                _HelpSection(
                  title: 'Serve a file over HTTP',
                  icon: Icons.link_rounded,
                  children: [
                    _HelpStep(
                      number: '1',
                      text:
                          'Choose the link icon beside a file to start a temporary '
                          'local HTTP proxy. The proxy supports byte-range requests, '
                          'so media players and other range-aware clients can seek '
                          'without downloading the entire file first.',
                    ),
                    _HelpStep(
                      number: '2',
                      text:
                          'Copy the displayed URL and open it in another app or '
                          'device. The proxy listens on 0.0.0.0 and an available '
                          'port; on another device, replace 0.0.0.0 with this '
                          'computer\'s network address.',
                    ),
                    _HelpStep(
                      number: '3',
                      text:
                          'If the file size is unknown, the app will ask before '
                          'serving. If you continue, the proxy downloads the entire '
                          'file into memory on its first request and keeps it cached '
                          'until it stops.',
                    ),
                    _HelpStep(
                      number: '4',
                      text:
                          'Stop serving in the proxy dialog or serve another file '
                          'to replace the current proxy. The proxy also stops when '
                          'the app closes.',
                    ),
                    _HelpStep(
                      number: '5',
                      text:
                          'Select one or more MP4 files with the playlist icon, '
                          'then choose Create playlist to serve an M3U8 playlist '
                          'with links to those files. This does not convert the '
                          'videos to HLS segments.',
                    ),
                    _HelpStep(
                      number: '6',
                      text:
                          'The proxy has no authentication. Anyone who can reach '
                          'this computer and port can access the served files, '
                          'so use it only on a trusted network.',
                    ),
                  ],
                ),
                SizedBox(height: 16),
                Text(
                  'AWS credentials and Google sign-in sessions are stored in '
                  'secure storage on this device. Service account JSON keys are '
                  'stored there too.',
                  style: TextStyle(
                    color: Color(0xFF52617A),
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

class _HelpSection extends StatelessWidget {
  const _HelpSection({
    required this.title,
    required this.icon,
    required this.children,
  });

  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 19, color: const Color(0xFF3157D5)),
            const SizedBox(width: 8),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 10),
        ...children,
      ],
    );
  }
}

class _HelpStep extends StatelessWidget {
  const _HelpStep({required this.number, required this.text});

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 21,
            height: 21,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Color(0xFFE8EDFF),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(
                color: Color(0xFF3157D5),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFF3E4A5E),
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
