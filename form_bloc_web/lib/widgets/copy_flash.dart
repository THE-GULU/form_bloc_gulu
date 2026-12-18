import 'package:flutter/material.dart';
import 'package:form_bloc_web/constants/style.dart';

void showCopyFlash({
  required BuildContext context,
  required EdgeInsets margin,
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Colors.transparent,
        elevation: 0,
        margin: margin,
        padding: EdgeInsets.zero,
        content: Align(
          alignment: Alignment.bottomRight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: mainGradient,
              borderRadius: BorderRadius.circular(8.0),
            ),
            child: const Padding(
              padding: EdgeInsets.all(12.0),
              child: Text(
                'Copied to Clipboard',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        ),
      ),
    );
}
