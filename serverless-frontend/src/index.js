import React from "react";
import ReactDOM from "react-dom/client";
import "./index.css";
import App from "./App";

import { Amplify } from "aws-amplify";
import awsconfig from "./aws-exports";
import { Authenticator } from "@aws-amplify/ui-react";
import "@aws-amplify/ui-react/styles.css";

Amplify.configure(awsconfig);

const root = ReactDOM.createRoot(document.getElementById("root"));
root.render(
  <React.StrictMode>
    <Authenticator>
      {({ signOut, user }) => (
        <>
          <div className="flex justify-between items-center px-4 py-2 bg-slate-900 text-white text-sm">
            <span>Signed in as: {user?.username}</span>
            <button
              onClick={signOut}
              className="text-xs px-2 py-1 bg-red-500 rounded hover:bg-red-600"
            >
              Sign out
            </button>
          </div>
          <App />
        </>
      )}
    </Authenticator>
  </React.StrictMode>
);
